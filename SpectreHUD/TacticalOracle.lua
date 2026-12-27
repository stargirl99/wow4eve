local _, ns = ...

-- Module 4: SpectreHUD Main Cockpit + Role-Adaptive Z-Order Priority Oracle + C_DamageMeter

local C = ns.Compositor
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

local function BindSpellReady(chain, stageName, spellID, cdCurve, timerBar)
	if not (C_Spell and C_Spell.GetSpellCooldownDuration and cdCurve) then
		chain:SetScalar(stageName, 0)
		return
	end
	local dur = C_Spell.GetSpellCooldownDuration(spellID, true)
	if not dur then
		chain:SetScalar(stageName, 1)
		return
	end
	if dur.EvaluateRemainingDuration then
		chain:SetScalar(stageName, dur:EvaluateRemainingDuration(cdCurve))
	else
		chain:SetScalar(stageName, 0)
	end
	if timerBar and timerBar.SetTimerDuration and Enum and Enum.StatusBarInterpolation and Enum.StatusBarTimerDirection then
		timerBar:SetTimerDuration(
			dur,
			Enum.StatusBarInterpolation.Immediate,
			Enum.StatusBarTimerDirection.RemainingTime
		)
	end
end

local function BindDamageMeterStrip(fontString, bar, metricEnum)
	if not (C_DamageMeter and C_DamageMeter.IsDamageMeterAvailable and C_DamageMeter.IsDamageMeterAvailable()) then
		fontString:SetText("C_DamageMeter: standby")
		return
	end
	if not (Enum and Enum.DamageMeterSessionType and Enum.DamageMeterType) then
		return
	end
	local metric = metricEnum or Enum.DamageMeterType.Dps
	local ok, session = pcall(
		C_DamageMeter.GetCombatSessionFromType,
		Enum.DamageMeterSessionType.CurrentFight,
		metric
	)
	if not ok or not session or not session.combatSources then
		fontString:SetText("METER: --")
		return
	end
	local label = (metric == Enum.DamageMeterType.Hps) and "HPS" or "DPS"
	for i = 1, #session.combatSources do
		local src = session.combatSources[i]
		if src.isLocalPlayer then
			if session.maxAmount then
				bar:SetMinMaxValues(0, session.maxAmount)
				bar:SetValue(src.totalAmount)
			end
			local val = src.amountPerSecond or src.totalAmount
			if AbbreviateNumbers then
				fontString:SetFormattedText("%s: %s", label, AbbreviateNumbers(val))
			else
				fontString:SetFormattedText("%s: %s", label, tostring(val))
			end
			return
		end
	end
end

function HUD.Build()
	if HUD.root then
		return
	end

	local profile, classKey = ns.GetPlayerProfile()
	HUD.profile = profile
	HUD.classKey = classKey

	local width = 344
	local innerW = width - 16
	local root = CreateFrame("Frame", "SpectreHUDRoot", UIParent, "BackdropTemplate")
	root:SetSize(width, 324)
	local pos = (ns.db and ns.db.pos) or { point = "CENTER", x = 0, y = -160 }
	root:SetPoint(pos.point, UIParent, pos.point, pos.x, pos.y)
	root:SetScale((ns.db and ns.db.scale) or 1.0)
	root:SetBackdrop({
		bgFile = "Interface\\Buttons\\WHITE8x8",
		edgeFile = "Interface\\Buttons\\WHITE8x8",
		edgeSize = 1,
	})
	root:SetBackdropColor(0.03, 0.04, 0.06, 0.90)
	root:SetBackdropBorderColor(0.24, 0.30, 0.38, 1.0)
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

	-- Header bar
	local title = root:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	title:SetPoint("TOPLEFT", root, "TOPLEFT", 8, -6)
	title:SetText("SPECTRE HUD // " .. classKey .. " (" .. string.upper(profile.role) .. ")")

	local badge = root:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	badge:SetPoint("TOPRIGHT", root, "TOPRIGHT", -8, -6)
	badge:SetText("OPEN")
	HUD.badge = badge

	-- Modules 1 & 2: Kill-Pace Subtractor + Cast-Race Comparator
	HUD.paceAndCast = ns.PaceAndCast.Build(root, innerW, -22)

	-- Module 3: Z-Order Tactical Priority Slot
	local muxHost = CreateFrame("Frame", nil, root)
	muxHost:SetSize(innerW, 46)
	muxHost:SetPoint("TOP", root, "TOP", 0, -124)

	local mux = C.CreatePriorityMux(muxHost, innerW, 46, 30)
	HUD.mux = mux

	local curves = C_CurveUtil and C_CurveUtil.CreateCurve and {
		cdReady = C.CurveLT(0.15),
		hpExec = C.CurveLT(0.20),
		hpDanger = C.CurveLT(0.35),
		pwrReady = C.CurveGTE(0.20),
	} or {}
	HUD.curves = curves

	-- Priority 1: Emergency Self-Defensive (<35% player HP + in combat + CD ready)
	mux:AddRule({
		id = "defensive",
		priority = 1,
		stages = { "combat", "low_hp", "cd_ready" },
		label = "EMERGENCY: " .. GetSpellNameSafe(profile.defensiveSpell, "Defensive"),
		sublabel = "PLAYER HP < 35% && OFF CD",
		icon = GetSpellIconSafe(profile.defensiveSpell),
		bgColor = { 0.24, 0.11, 0.03 },
		borderColor = { 1.0, 0.62, 0.14 },
		update = function(r)
			r.chain:SetScalar("combat", UnitAffectingCombat("player") and 1 or 0)
			if UnitHealthPercent and curves.hpDanger then
				r.chain:SetScalar("low_hp", UnitHealthPercent("player", false, curves.hpDanger))
			else
				r.chain:SetScalar("low_hp", 0)
			end
			BindSpellReady(r.chain, "cd_ready", profile.defensiveSpell, curves.cdReady, r.timerBar)
		end,
	})

	-- Priority 2: Execute / Kill Window (<20% target HP + usable + power >= 20%)
	mux:AddRule({
		id = "execute",
		priority = 2,
		stages = { "hostile", "target_exec", "usable", "power" },
		label = "EXECUTE: " .. GetSpellNameSafe(profile.executeSpell, "Execute"),
		sublabel = "TARGET HP < 20% && RESOURCE READY",
		icon = GetSpellIconSafe(profile.executeSpell),
		bgColor = { 0.20, 0.05, 0.25 },
		borderColor = { 0.86, 0.34, 1.0 },
		update = function(r)
			local hostile = UnitExists("target") and UnitCanAttack("player", "target") and not UnitIsDead("target")
			r.chain:SetScalar("hostile", hostile and 1 or 0)
			if hostile and UnitHealthPercent and curves.hpExec then
				r.chain:SetScalar("target_exec", UnitHealthPercent("target", false, curves.hpExec))
			else
				r.chain:SetScalar("target_exec", 0)
			end
			if C_Spell and C_Spell.IsSpellUsable then
				r.chain:SetBool("usable", C_Spell.IsSpellUsable(profile.executeSpell), false)
			else
				r.chain:SetScalar("usable", 1)
			end
			if UnitPowerPercent and curves.pwrReady then
				r.chain:SetScalar("power", UnitPowerPercent("player", profile.powerType, false, curves.pwrReady))
			else
				r.chain:SetScalar("power", 1)
			end
		end,
	})

	-- Priority 3: Baseline Filler
	mux:AddRule({
		id = "filler",
		priority = 3,
		stages = { "hostile", "cd_ready" },
		label = "FILLER: " .. GetSpellNameSafe(profile.fillerSpell, "Filler"),
		sublabel = "BASELINE ROTATION",
		icon = GetSpellIconSafe(profile.fillerSpell),
		bgColor = { 0.06, 0.08, 0.12 },
		borderColor = { 0.42, 0.56, 0.72 },
		update = function(r)
			local hostile = UnitExists("target") and UnitCanAttack("player", "target") and not UnitIsDead("target")
			r.chain:SetScalar("hostile", hostile and 1 or 0)
			BindSpellReady(r.chain, "cd_ready", profile.fillerSpell, curves.cdReady, r.timerBar)
		end,
	})

	-- Module 4: Click-Castable Party/Focus Triage Radar
	HUD.triage = ns.TriageGrid.Build(root, innerW, -178, profile)

	-- Module 5: Native C_DamageMeter Strip (role-adaptive: HPS for healers, DPS otherwise)
	local meterBar = CreateFrame("StatusBar", nil, root, "BackdropTemplate")
	meterBar:SetSize(innerW, 14)
	meterBar:SetPoint("BOTTOM", root, "BOTTOM", 0, 8)
	meterBar:SetStatusBarTexture("Interface\\TargetingFrame\\UI-StatusBar")
	meterBar:SetStatusBarColor(0.24, 0.66, 0.76, 0.85)
	meterBar:SetBackdrop({
		bgFile = "Interface\\Buttons\\WHITE8x8",
		edgeFile = "Interface\\Buttons\\WHITE8x8",
		edgeSize = 1,
	})
	meterBar:SetBackdropColor(0.05, 0.06, 0.08, 0.95)
	meterBar:SetBackdropBorderColor(0.20, 0.24, 0.30, 1.0)
	meterBar:SetMinMaxValues(0, 1)
	meterBar:SetValue(0)
	HUD.meterBar = meterBar

	local meterText = meterBar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	meterText:SetPoint("LEFT", meterBar, "LEFT", 4, 0)
	meterText:SetText("METER: --")
	HUD.meterText = meterText
end

function HUD.Update()
	if not HUD.root then
		return
	end
	HUD.badge:SetText(ns.IsRestricted() and "|cffff5566SECRET LOCK|r" or "|cff66dd99OPEN|r")
	HUD.paceAndCast:Update(HUD.profile)
	HUD.mux:EvaluateAll()
	if ns.db.showTriage then
		HUD.triage.container:Show()
		HUD.triage:UpdateAll()
	else
		HUD.triage.container:Hide()
	end
	if ns.db.showDamageMeter then
		local metric = (HUD.profile.role == "healer" and Enum and Enum.DamageMeterType)
			and Enum.DamageMeterType.Hps
			or (Enum and Enum.DamageMeterType and Enum.DamageMeterType.Dps)
		BindDamageMeterStrip(HUD.meterText, HUD.meterBar, metric)
	end
end

ns.OnStateDirty = HUD.Update

ns.SetEditModeHighlight = function(active)
	if not HUD.root then
		return
	end
	if active then
		HUD.root:SetBackdropBorderColor(0.32, 0.92, 0.76, 1.0)
	else
		HUD.root:SetBackdropBorderColor(0.24, 0.30, 0.38, 1.0)
	end
end

local EVENTS = {
	"PLAYER_TARGET_CHANGED",
	"PLAYER_FOCUS_CHANGED",
	"GROUP_ROSTER_UPDATE",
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
	"LOSS_OF_CONTROL_ADDED",
	"LOSS_OF_CONTROL_UPDATE",
}

ns.On("PLAYER_LOGIN", function()
	HUD.Build()
	for i = 1, #EVENTS do
		ns.On(EVENTS[i], HUD.Update)
	end
	if C_Timer and C_Timer.NewTicker then
		HUD.ticker = C_Timer.NewTicker(0.10, HUD.Update)
	end
	HUD.Update()
	ns.Print("ready (/spectre mode | lock | triage | class <CLASS>)")
end)

SLASH_SPECTREHUD1 = "/spectre"
SlashCmdList["SPECTREHUD"] = function(msg)
	local cmd, arg = string.match(string.lower(msg or ""), "^(%S*)%s*(.*)$")
	if cmd == "mode" then
		ns.db.paceMode = (ns.db.paceMode == "mana_vs_boss") and "duel_hp" or "mana_vs_boss"
		ns.Print("pace subtractor mode: " .. ns.db.paceMode)
		HUD.Update()
	elseif cmd == "lock" then
		ns.db.locked = not ns.db.locked
		ns.Print("HUD " .. (ns.db.locked and "locked" or "unlocked"))
	elseif cmd == "triage" then
		ns.db.showTriage = not ns.db.showTriage
		HUD.Update()
	elseif cmd == "class" and arg ~= "" then
		local upper = string.upper(arg)
		if ns.CLASS_PROFILES[upper] then
			ns.db.classOverride = upper
			ns.Print("class profile set to " .. upper .. " (reload UI to rebind secure clicks)")
		else
			ns.Print("unknown class: " .. upper)
		end
	else
		ns.Print("commands: /spectre mode | lock | triage | class <PRIEST|WARRIOR|MAGE|...>")
	end
end
