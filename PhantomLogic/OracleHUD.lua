local _, ns = ...

-- Phantom Oracle HUD
-- Assembles a 5-rule Z-Order Priority Mux, a 4-band One-Hot Phase Decoder,
-- a native Blizzard_AuraContainer slot, and secret-safe telemetry bars into
-- a single zero-branch combat HUD.

local Gates = ns.Gates
local Sensors = ns.Sensors

local PRESETS = {
	warrior = {
		label = "Warrior",
		powerType = Enum and Enum.PowerType and Enum.PowerType.Rage or 1,
		kickSpell = 6552,      -- Pummel
		executeSpell = 5308,   -- Execute
		dotSpell = 772,        -- Rend
		defensiveSpell = 871,  -- Shield Wall
		fillerSpell = 1464,    -- Slam / filler
	},
	rogue = {
		label = "Rogue",
		powerType = Enum and Enum.PowerType and Enum.PowerType.Energy or 3,
		kickSpell = 1766,      -- Kick
		executeSpell = 2098,   -- Eviscerate / finisher
		dotSpell = 1943,       -- Rupture
		defensiveSpell = 5277, -- Evasion
		fillerSpell = 1752,    -- Sinister Strike
	},
	mage = {
		label = "Mage",
		powerType = Enum and Enum.PowerType and Enum.PowerType.Mana or 0,
		kickSpell = 2139,      -- Counterspell
		executeSpell = 2948,   -- Scorch / execute slot
		dotSpell = 11366,      -- Pyroblast DoT
		defensiveSpell = 11426,-- Ice Barrier
		fillerSpell = 133,     -- Fireball
	},
}

local HUD = {}
ns.HUD = HUD

local function GetSpellIconSafe(spellID)
	if C_Spell and C_Spell.GetSpellInfo then
		local info = C_Spell.GetSpellInfo(spellID)
		if info and info.iconID then
			return info.iconID
		end
	end
	return 134400
end

local function GetSpellNameSafe(spellID, fallback)
	if C_Spell and C_Spell.GetSpellName then
		return C_Spell.GetSpellName(spellID) or fallback
	end
	return fallback
end

function HUD.Build()
	if HUD.root then
		return
	end

	Sensors.InitCurves()

	local presetKey = (ns.db and ns.db.preset) or "warrior"
	local cfg = PRESETS[presetKey] or PRESETS.warrior
	HUD.cfg = cfg

	local root = CreateFrame("Frame", "PhantomLogicHUD", UIParent, "BackdropTemplate")
	root:SetSize(320, 152)
	local pos = (ns.db and ns.db.pos) or { point = "CENTER", x = 0, y = -140 }
	root:SetPoint(pos.point, UIParent, pos.point, pos.x, pos.y)
	root:SetScale((ns.db and ns.db.scale) or 1.0)
	root:SetBackdrop({
		bgFile = "Interface\\Buttons\\WHITE8x8",
		edgeFile = "Interface\\Buttons\\WHITE8x8",
		edgeSize = 1,
	})
	root:SetBackdropColor(0.04, 0.04, 0.06, 0.88)
	root:SetBackdropBorderColor(0.24, 0.22, 0.34, 0.95)
	root:SetMovable(true)
	root:EnableMouse(true)
	root:RegisterForDrag("LeftButton")
	root:SetScript("OnDragStart", function(self)
		if not (ns.db and ns.db.locked) and not InCombatLockdown() then
			self:StartMoving()
		end
	end)
	root:SetScript("OnDragStop", function(self)
		self:StopMovingOrSizing()
		local point, _, _, x, y = self:GetPoint()
		if ns.db then
			ns.db.pos = { point = point, x = math.floor(x + 0.5), y = math.floor(y + 0.5) }
		end
	end)
	HUD.root = root

	-- Header strip: restriction indicator + preset tag.
	local header = root:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	header:SetPoint("TOPLEFT", root, "TOPLEFT", 8, -6)
	header:SetText("PHANTOM LOGIC // " .. string.upper(cfg.label))
	HUD.header = header

	local badge = root:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	badge:SetPoint("TOPRIGHT", root, "TOPRIGHT", -8, -6)
	badge:SetText("OPEN")
	HUD.badge = badge

	-- 1) 4-Band One-Hot Phase Decoder driven purely by UnitHealthPercent curves.
	local phaseBands = {
		{ label = "EXEC <20%", lo = 0.00, hi = 0.20, color = { 0.82, 0.14, 0.22 } },
		{ label = "BURN 20-35", lo = 0.20, hi = 0.35, color = { 0.85, 0.45, 0.12 } },
		{ label = "MID 35-80", lo = 0.35, hi = 0.80, color = { 0.16, 0.56, 0.78 } },
		{ label = "OPEN >80%", lo = 0.80, hi = 1.01, color = { 0.18, 0.66, 0.38 } },
	}
	local phaseDecoder = Gates.CreateBandDecoder(root, phaseBands, 304, 18)
	phaseDecoder.frame:SetPoint("TOP", root, "TOP", 0, -22)
	HUD.phaseDecoder = phaseDecoder

	-- 2) Z-Order Priority Mux (left) + Native AuraContainer slot (right).
	local muxHost = CreateFrame("Frame", nil, root)
	muxHost:SetSize(256, 56)
	muxHost:SetPoint("TOPLEFT", root, "TOPLEFT", 8, -46)

	local mux = Gates.CreatePriorityMux(muxHost, 256, 56, 30)
	HUD.mux = mux

	-- Priority 1: INTERRUPT NOW
	-- Circuit: (Target Casting) AND (NOT notInterruptible) AND (Kick Off CD)
	mux:AddRule({
		id = "interrupt",
		priority = 1,
		stages = { "casting", "kickable", "cd_ready" },
		label = "INTERRUPT: " .. GetSpellNameSafe(cfg.kickSpell, "Kick"),
		sublabel = "Gate: CAST && !UNINT && CD_READY",
		icon = GetSpellIconSafe(cfg.kickSpell),
		bgColor = { 0.24, 0.05, 0.08 },
		borderColor = { 1.00, 0.22, 0.30 },
		update = function(rule)
			Sensors.BindInterruptibleCast(rule.chain, "casting", "kickable", "target", rule.timerBar)
			Sensors.BindSpellReady(rule.chain, "cd_ready", cfg.kickSpell)
		end,
	})

	-- Priority 2: EMERGENCY DEFENSIVE
	-- Circuit: (In Combat) AND (Player HP < 35%) AND (Defensive Off CD)
	mux:AddRule({
		id = "defensive",
		priority = 2,
		stages = { "combat", "low_hp", "cd_ready" },
		label = "DEFENSIVE: " .. GetSpellNameSafe(cfg.defensiveSpell, "Wall"),
		sublabel = "Gate: COMBAT && PLAYER_HP<35% && CD",
		icon = GetSpellIconSafe(cfg.defensiveSpell),
		bgColor = { 0.22, 0.12, 0.03 },
		borderColor = { 1.00, 0.65, 0.15 },
		update = function(rule)
			rule.chain:SetScalar("combat", UnitAffectingCombat("player") and 1 or 0)
			Sensors.BindHealthCurve(rule.chain, "low_hp", "player", Sensors.Curves.HP_LT_35, false)
			Sensors.BindSpellReady(rule.chain, "cd_ready", cfg.defensiveSpell, rule.timerBar)
		end,
	})

	-- Priority 3: EXECUTE PHASE
	-- Circuit: (Hostile Alive) AND (Target HP < 20%) AND (Execute Usable) AND (Power >= 20%)
	mux:AddRule({
		id = "execute",
		priority = 3,
		stages = { "hostile", "target_exec", "usable", "power" },
		label = "EXECUTE: " .. GetSpellNameSafe(cfg.executeSpell, "Execute"),
		sublabel = "Gate: HOSTILE && HP<20% && USABLE && PWR",
		icon = GetSpellIconSafe(cfg.executeSpell),
		bgColor = { 0.19, 0.06, 0.24 },
		borderColor = { 0.85, 0.35, 1.00 },
		update = function(rule)
			rule.chain:SetScalar("hostile", Sensors.UnitHostileAlive("target") and 1 or 0)
			Sensors.BindHealthCurve(rule.chain, "target_exec", "target", Sensors.Curves.HP_LT_20, false)
			Sensors.BindSpellUsable(rule.chain, "usable", cfg.executeSpell)
			Sensors.BindPowerCurve(rule.chain, "power", "player", cfg.powerType, Sensors.Curves.Power_GTE_20)
		end,
	})

	-- Priority 4: PANDEMIC DOT REFRESH
	-- Circuit: (Hostile Alive) AND (Player DoT < 30% remaining) AND (Spell Usable)
	mux:AddRule({
		id = "pandemic",
		priority = 4,
		stages = { "hostile", "pandemic", "usable" },
		label = "REFRESH: " .. GetSpellNameSafe(cfg.dotSpell, "DoT"),
		sublabel = "Gate: HOSTILE && AURA_REM<30% && USABLE",
		icon = GetSpellIconSafe(cfg.dotSpell),
		bgColor = { 0.05, 0.16, 0.20 },
		borderColor = { 0.25, 0.85, 0.95 },
		update = function(rule)
			rule.chain:SetScalar("hostile", Sensors.UnitHostileAlive("target") and 1 or 0)
			Sensors.BindAuraPandemic(rule.chain, "pandemic", "target", cfg.dotSpell, rule.timerBar)
			Sensors.BindSpellUsable(rule.chain, "usable", cfg.dotSpell)
		end,
	})

	-- Priority 5: BASELINE FILLER (always-on bottom layer of Z-stack)
	mux:AddRule({
		id = "filler",
		priority = 5,
		stages = { "hostile", "cd_ready" },
		label = "FILLER: " .. GetSpellNameSafe(cfg.fillerSpell, "Filler"),
		sublabel = "Gate: HOSTILE && CD_READY (fallback)",
		icon = GetSpellIconSafe(cfg.fillerSpell),
		bgColor = { 0.07, 0.09, 0.12 },
		borderColor = { 0.45, 0.55, 0.70 },
		update = function(rule)
			rule.chain:SetScalar("hostile", Sensors.UnitHostileAlive("target") and 1 or 0)
			Sensors.BindSpellReady(rule.chain, "cd_ready", cfg.fillerSpell, rule.timerBar)
		end,
	})

	-- Native Blizzard_AuraContainer slot to the right of the Priority Mux.
	local auraBox = CreateFrame("Frame", nil, root, "BackdropTemplate")
	auraBox:SetSize(42, 56)
	auraBox:SetPoint("TOPRIGHT", root, "TOPRIGHT", -8, -46)
	auraBox:SetBackdrop({
		bgFile = "Interface\\Buttons\\WHITE8x8",
		edgeFile = "Interface\\Buttons\\WHITE8x8",
		edgeSize = 1,
	})
	auraBox:SetBackdropColor(0.06, 0.06, 0.09, 0.95)
	auraBox:SetBackdropBorderColor(0.28, 0.28, 0.36, 1.0)
	HUD.auraContainer = Sensors.CreateManagedAuraSlot(auraBox, "target", "tracked_dot", "HARMFUL|PLAYER", { cfg.dotSpell })

	-- 3) Secret-safe Target Health + Absorb Bar (zero Lua math on health).
	local hpBar = CreateFrame("StatusBar", nil, root, "BackdropTemplate")
	hpBar:SetSize(304, 18)
	hpBar:SetPoint("TOP", root, "TOP", 0, -108)
	hpBar:SetStatusBarTexture("Interface\\TargetingFrame\\UI-StatusBar")
	hpBar:SetBackdrop({
		bgFile = "Interface\\Buttons\\WHITE8x8",
		edgeFile = "Interface\\Buttons\\WHITE8x8",
		edgeSize = 1,
	})
	hpBar:SetBackdropColor(0.05, 0.05, 0.07, 0.95)
	hpBar:SetBackdropBorderColor(0.20, 0.22, 0.28, 1.0)
	hpBar:SetMinMaxValues(0, 1)
	hpBar:SetValue(0)
	HUD.hpBar = hpBar

	local hpText = hpBar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	hpText:SetPoint("CENTER")
	hpText:SetText("NO TARGET")
	HUD.hpText = hpText

	-- Optional C++ heal prediction calculator when exposed by client build.
	if CreateUnitHealPredictionCalculator then
		HUD.healCalc = CreateUnitHealPredictionCalculator()
	end

	-- 4) C_DamageMeter strip at the bottom.
	local dpsBar = CreateFrame("StatusBar", nil, root)
	dpsBar:SetSize(304, 14)
	dpsBar:SetPoint("BOTTOM", root, "BOTTOM", 0, 6)
	dpsBar:SetStatusBarTexture("Interface\\TargetingFrame\\UI-StatusBar")
	dpsBar:SetStatusBarColor(0.54, 0.36, 0.78, 0.85)
	dpsBar:SetMinMaxValues(0, 1)
	dpsBar:SetValue(0)
	HUD.dpsBar = dpsBar

	local dpsText = dpsBar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	dpsText:SetPoint("LEFT", dpsBar, "LEFT", 4, 0)
	dpsText:SetText("DPS: --")
	HUD.dpsText = dpsText
end

function HUD.UpdateTelemetry()
	if not HUD.root then
		return
	end

	if ns.IsAnyCombatRestrictionActive() then
		HUD.badge:SetText("|cffff5566SECRET MODE|r")
	else
		HUD.badge:SetText("|cff66dd99OPEN|r")
	end

	HUD.phaseDecoder:UpdateFromUnitHealth("target")
	HUD.mux:EvaluateAll()

	if UnitExists("target") then
		-- StatusBar accepts secret numbers directly C-side.
		HUD.hpBar:SetMinMaxValues(0, UnitHealthMax("target"))
		HUD.hpBar:SetValue(UnitHealth("target"))

		if UnitHealthPercent and Sensors.Curves.HealthTint then
			local c = UnitHealthPercent("target", false, Sensors.Curves.HealthTint)
			if c and c.GetRGB then
				HUD.hpBar:SetStatusBarColor(c:GetRGB())
			end
		end

		if HUD.healCalc and UnitGetDetailedHealPrediction then
			pcall(UnitGetDetailedHealPrediction, "target", "player", HUD.healCalc)
		end

		local absorbTag = Sensors.FormatSecretAbsorb("target")
		if UnitHealthPercent and CurveConstants and CurveConstants.ScaleTo100 then
			local pct = UnitHealthPercent("target", true, CurveConstants.ScaleTo100)
			HUD.hpText:SetFormattedText("%.0f%%%s", pct, absorbTag)
		else
			HUD.hpText:SetText(UnitName("target") or "TARGET")
		end
	else
		HUD.hpBar:SetMinMaxValues(0, 1)
		HUD.hpBar:SetValue(0)
		HUD.hpText:SetText("NO TARGET")
	end

	if HUD.auraContainer and HUD.auraContainer.UpdateAllAuras then
		pcall(HUD.auraContainer.UpdateAllAuras, HUD.auraContainer)
	end

	Sensors.BindLiveDamageMeter(HUD.dpsText, HUD.dpsBar)
end

ns.OnRestrictionChanged = function()
	HUD.UpdateTelemetry()
end

local TICK_EVENTS = {
	"PLAYER_TARGET_CHANGED",
	"UNIT_HEALTH",
	"UNIT_MAXHEALTH",
	"UNIT_POWER_UPDATE",
	"UNIT_AURA",
	"UNIT_SPELLCAST_START",
	"UNIT_SPELLCAST_STOP",
	"UNIT_SPELLCAST_FAILED",
	"UNIT_SPELLCAST_INTERRUPTED",
	"UNIT_SPELLCAST_CHANNEL_START",
	"UNIT_SPELLCAST_CHANNEL_STOP",
	"SPELL_UPDATE_COOLDOWN",
	"SPELL_UPDATE_USABLE",
}

ns.On("PLAYER_LOGIN", function()
	HUD.Build()
	for i = 1, #TICK_EVENTS do
		ns.On(TICK_EVENTS[i], HUD.UpdateTelemetry)
	end

	-- Periodic refresh for live DurationObject countdown thresholds and C_DamageMeter.
	if C_Timer and C_Timer.NewTicker then
		HUD.ticker = C_Timer.NewTicker(0.10, HUD.UpdateTelemetry)
	end

	HUD.UpdateTelemetry()

	local info = ns.GetClientInfo()
	ns.Print(string.format(
		"loaded (build %s, toc %s, camelot=%s). /phantom for commands",
		tostring(info.build),
		tostring(info.toc),
		tostring(info.isCamelot)
	))
end)

SLASH_PHANTOMLOGIC1 = "/phantom"
SlashCmdList["PHANTOMLOGIC"] = function(msg)
	local cmd, arg = string.match(string.lower(msg or ""), "^(%S*)%s*(.*)$")
	if cmd == "preset" and PRESETS[arg] then
		ns.db.preset = arg
		ns.Print("preset set to " .. arg .. " (reload UI to rewire spell IDs)")
	elseif cmd == "lock" then
		ns.db.locked = not ns.db.locked
		ns.Print("HUD " .. (ns.db.locked and "locked" or "unlocked"))
	elseif cmd == "status" then
		local r = ns.RefreshRestrictions()
		ns.Print(string.format(
			"restrictions: combat=%s encounter=%s pvp=%s m+=%s",
			tostring(r.Combat), tostring(r.Encounter), tostring(r.PvPMatch), tostring(r.ChallengeMode)
		))
	else
		ns.Print("commands: /phantom preset <warrior|rogue|mage> | /phantom lock | /phantom status")
	end
end
