local _, ns = ...

-- Module 2: PvP Advantage Suite
--   1. Anti-Fake-Cast Interrupt Coach:
--      Uses EvaluateElapsedPercent(CurveBand(0.35, 0.95)) on UnitCastingDuration
--      chained with (!notInterruptible) AND (Kick Off CD). Ignores early fake-cast
--      bait (<35% cast elapsed) and flashes KICK NOW only once the caster commits.
--   2. Cross-Unit Healer-CC Kill Window:
--      Correlates TWO separate units:
--      (Focus Enemy Healer CC'd via C_LossOfControl) AND (Target HP < 55%) AND (Burst Ready).
--   3. Nameplate Kill-Beacons:
--      Attaches zero-branch Execute (<20%), Stun/CC timer, and Blizzard_AuraContainer
--      stealable/purgeable magic-buff beacons directly onto enemy nameplates.

local PvP = {}
ns.PvP = PvP

local plateOverlays = {}

local function BindSpellReady(chain, stageName, spellID, cdCurve)
	if not (C_Spell and C_Spell.GetSpellCooldownDuration and cdCurve) then
		chain:SetScalar(stageName, 0)
		return
	end
	local dur = C_Spell.GetSpellCooldownDuration(spellID, true)
	if not dur then
		chain:SetScalar(stageName, 1)
	elseif dur.EvaluateRemainingDuration then
		chain:SetScalar(stageName, dur:EvaluateRemainingDuration(cdCurve))
	else
		chain:SetScalar(stageName, 0)
	end
end

local function ApplyDurationBar(bar, dur)
	if dur and bar.SetTimerDuration and Enum and Enum.StatusBarInterpolation and Enum.StatusBarTimerDirection then
		bar:SetTimerDuration(
			dur,
			Enum.StatusBarInterpolation.Immediate,
			Enum.StatusBarTimerDirection.RemainingTime
		)
	else
		bar:SetMinMaxValues(0, 1)
		bar:SetValue(0)
	end
end

local function GetUnitCCCount(unit)
	if not (UnitExists(unit) and C_LossOfControl and C_LossOfControl.GetActiveLossOfControlDataCountByUnit) then
		return 0
	end
	local ok, count = pcall(C_LossOfControl.GetActiveLossOfControlDataCountByUnit, unit)
	return (ok and type(count) == "number") and count or 0
end

local function AttachNameplateBeacon(unit)
	if not (C_NamePlate and C_NamePlate.GetNamePlateForUnit) then
		return
	end
	local plate = C_NamePlate.GetNamePlateForUnit(unit)
	if not plate or plateOverlays[plate] then
		return
	end

	local box = CreateFrame("Frame", nil, plate)
	box:SetSize(74, 18)
	box:SetPoint("BOTTOM", plate, "TOP", 0, 4)

	-- Execute (<20% HP) badge driven purely by CurveLT(0.20).
	local execBadge = CreateFrame("Frame", nil, box, "BackdropTemplate")
	execBadge:SetSize(34, 14)
	execBadge:SetPoint("LEFT", box, "LEFT", 0, 0)
	execBadge:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8x8", edgeFile = "Interface\\Buttons\\WHITE8x8", edgeSize = 1 })
	execBadge:SetBackdropColor(0.88, 0.10, 0.22, 0.95)
	execBadge:SetBackdropBorderColor(1, 0.85, 0.85, 1)
	execBadge:SetAlpha(0)
	local execTxt = execBadge:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	execTxt:SetPoint("CENTER")
	execTxt:SetText("KILL")

	-- Stealable / purgeable Magic buff indicator via Blizzard_AuraContainer.
	local purgeSlot = nil
	if C_AddOns and C_AddOns.IsAddOnLoaded and not C_AddOns.IsAddOnLoaded("Blizzard_AuraContainer") then
		pcall(C_AddOns.LoadAddOn, "Blizzard_AuraContainer")
	end
	local ok, container = pcall(CreateFrame, "AuraContainer", nil, box, "CustomAuraContainerTemplate")
	if ok and container then
		container:SetSize(16, 16)
		container:SetPoint("RIGHT", box, "RIGHT", 0, 0)
		container:SetUnit(unit)
		container:AddAuraSlot("purgeable", "HELPFUL", {
			candidateFilters = {
				includeDispelTypes = { Magic = true },
			},
			initializeFrame = function(btn)
				btn:SetSize(16, 16)
				btn:SetPoint("CENTER", container, "CENTER")
			end,
		})
		purgeSlot = container
	end

	-- Stun / CC countdown bar along bottom of beacon.
	local ccBar = CreateFrame("StatusBar", nil, box)
	ccBar:SetSize(74, 3)
	ccBar:SetPoint("BOTTOM", box, "BOTTOM", 0, 0)
	ccBar:SetStatusBarTexture("Interface\\Buttons\\WHITE8x8")
	ccBar:SetStatusBarColor(0.82, 0.34, 1.0, 1.0)
	ccBar:SetMinMaxValues(0, 1)
	ccBar:SetValue(0)

	plateOverlays[plate] = {
		unit = unit,
		box = box,
		execBadge = execBadge,
		purgeSlot = purgeSlot,
		ccBar = ccBar,
	}
end

function PvP.Build()
	if PvP.root then
		return
	end

	local width = 340
	local innerW = width - 16
	local root = CreateFrame("Frame", "SixthSenseHUD", UIParent, "BackdropTemplate")
	root:SetSize(width, 166)
	local pos = (ns.db and ns.db.pos) or { point = "CENTER", x = 0, y = 180 }
	root:SetPoint(pos.point, UIParent, pos.point, pos.x, pos.y)
	root:SetBackdrop({
		bgFile = "Interface\\Buttons\\WHITE8x8",
		edgeFile = "Interface\\Buttons\\WHITE8x8",
		edgeSize = 1,
	})
	root:SetBackdropColor(0.03, 0.04, 0.06, 0.92)
	root:SetBackdropBorderColor(0.32, 0.18, 0.28, 1.0)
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
	PvP.root = root

	local hdr = root:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	hdr:SetPoint("TOPLEFT", root, "TOPLEFT", 8, -6)
	hdr:SetText("SIXTH SENSE // PVP TACTICAL ADVANTAGE")

	local modeLbl = root:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	modeLbl:SetPoint("TOPRIGHT", root, "TOPRIGHT", -8, -6)
	modeLbl:SetText("HUNTER")
	PvP.modeLbl = modeLbl

	-- Module 1: GPU Additive Focus-Fire Counter
	ns.Sniper.Build(root, innerW, -22)

	-- Module 2: Anti-Fake-Cast Interrupt Coach
	local kickBox = CreateFrame("Frame", nil, root, "BackdropTemplate")
	kickBox:SetSize(innerW, 40)
	kickBox:SetPoint("TOP", root, "TOP", 0, -62)
	kickBox:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8x8", edgeFile = "Interface\\Buttons\\WHITE8x8", edgeSize = 1 })
	kickBox:SetBackdropColor(0.05, 0.06, 0.09, 0.96)
	kickBox:SetBackdropBorderColor(0.22, 0.25, 0.34, 1.0)

	local castBar = CreateFrame("StatusBar", nil, kickBox)
	castBar:SetAllPoints(kickBox)
	castBar:SetStatusBarTexture("Interface\\TargetingFrame\\UI-StatusBar")
	castBar:SetStatusBarColor(0.90, 0.58, 0.14, 0.55)
	castBar:SetMinMaxValues(0, 1)
	castBar:SetValue(0)
	PvP.castBar = castBar

	local baitLbl = castBar:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	baitLbl:SetPoint("CENTER")
	baitLbl:SetText("ANTI-FAKE-CAST COACH  [WAIT FOR >35% COMMIT]")

	-- 4-Stage AND Gate: casting && !uninterruptible && kick_ready && elapsed in [0.35, 0.95]
	local kickChain = ns.CreateAndChain(kickBox, { "casting", "kickable", "kick_ready", "committed" }, kickBox:GetFrameLevel() + 4)
	local kickAlert = CreateFrame("Frame", nil, kickChain.leaf, "BackdropTemplate")
	kickAlert:SetAllPoints(kickBox)
	kickAlert:SetFrameLevel(kickBox:GetFrameLevel() + 5)
	kickAlert:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8x8", edgeFile = "Interface\\Buttons\\WHITE8x8", edgeSize = 2 })
	kickAlert:SetBackdropColor(0.86, 0.08, 0.18, 0.98)
	kickAlert:SetBackdropBorderColor(1.0, 0.90, 0.30, 1.0)
	local kickTxt = kickAlert:CreateFontString(nil, "OVERLAY", "GameFontHighlightLarge")
	kickTxt:SetPoint("CENTER")
	kickTxt:SetText("COMMITTED CAST — KICK NOW!")
	PvP.kickChain = kickChain

	-- Module 3: Cross-Unit Kill Window (Focus Healer CC'd + Target <55% + Burst Ready)
	local kwBox = CreateFrame("Frame", nil, root, "BackdropTemplate")
	kwBox:SetSize(innerW, 48)
	kwBox:SetPoint("BOTTOM", root, "BOTTOM", 0, 8)
	kwBox:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8x8", edgeFile = "Interface\\Buttons\\WHITE8x8", edgeSize = 1 })
	kwBox:SetBackdropColor(0.05, 0.06, 0.09, 0.96)
	kwBox:SetBackdropBorderColor(0.22, 0.25, 0.34, 1.0)

	local kwIdle = kwBox:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	kwIdle:SetPoint("CENTER")
	kwIdle:SetText("KILL WINDOW STANDBY  [SET ENEMY HEALER AS /FOCUS]")

	local kwChain = ns.CreateAndChain(kwBox, { "healer_cc", "target_hurt", "burst_ready" }, kwBox:GetFrameLevel() + 4)
	local kwBanner = CreateFrame("Frame", nil, kwChain.leaf, "BackdropTemplate")
	kwBanner:SetAllPoints(kwBox)
	kwBanner:SetFrameLevel(kwBox:GetFrameLevel() + 5)
	kwBanner:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8x8", edgeFile = "Interface\\Buttons\\WHITE8x8", edgeSize = 2 })
	kwBanner:SetBackdropColor(0.45, 0.08, 0.56, 0.98)
	kwBanner:SetBackdropBorderColor(0.95, 0.45, 1.0, 1.0)

	local kwTxt = kwBanner:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
	kwTxt:SetPoint("TOP", kwBanner, "TOP", 0, -6)
	kwTxt:SetText("KILL WINDOW OPEN — HEALER CC'D — SEND BURST!")

	local healerCCBar = CreateFrame("StatusBar", nil, kwBanner)
	healerCCBar:SetHeight(8)
	healerCCBar:SetPoint("BOTTOMLEFT", kwBanner, "BOTTOMLEFT", 4, 4)
	healerCCBar:SetPoint("BOTTOMRIGHT", kwBanner, "BOTTOMRIGHT", -4, 4)
	healerCCBar:SetStatusBarTexture("Interface\\TargetingFrame\\UI-StatusBar")
	healerCCBar:SetStatusBarColor(0.95, 0.45, 1.0, 1.0)
	healerCCBar:SetMinMaxValues(0, 1)
	healerCCBar:SetValue(0)

	PvP.kwChain = kwChain
	PvP.healerCCBar = healerCCBar

	PvP.curves = {
		cdReady = ns.CurveLT(0.15),
		exec20 = ns.CurveLT(0.20),
		hurt55 = ns.CurveLT(0.55),
		committed = ns.CurveBand(0.35, 0.95),
	}
end

function PvP.Update()
	if not PvP.root then
		return
	end

	PvP.modeLbl:SetText(ns.IsSecretMode() and "|cffff5566COMPOSITOR|r" or "|cff66dd99HUNTER+AUDIO|r")
	ns.Sniper.Update()

	local hostileTarget = UnitExists("target") and UnitCanAttack("player", "target") and not UnitIsDead("target")

	-- 1) Anti-Fake-Cast Interrupt Coach
	if hostileTarget then
		local name, _, _, _, _, _, _, notInt = UnitCastingInfo("target")
		local dur = nil
		if ns.IsPresent(name) then
			dur = UnitCastingDuration and UnitCastingDuration("target") or nil
		else
			name, _, _, _, _, _, notInt = UnitChannelInfo("target")
			if ns.IsPresent(name) then
				dur = UnitChannelDuration and UnitChannelDuration("target") or nil
			end
		end

		ApplyDurationBar(PvP.castBar, dur)
		if ns.IsPresent(name) then
			PvP.kickChain:SetScalar("casting", 1)
			PvP.kickChain:SetBool("kickable", notInt, true)
			BindSpellReady(PvP.kickChain, "kick_ready", ns.db.kickSpell, PvP.curves.cdReady)
			if dur and dur.EvaluateElapsedPercent and PvP.curves.committed then
				PvP.kickChain:SetScalar("committed", dur:EvaluateElapsedPercent(PvP.curves.committed))
			else
				PvP.kickChain:SetScalar("committed", 1)
			end
		else
			PvP.kickChain:ForceOff()
		end
	else
		PvP.castBar:SetValue(0)
		PvP.kickChain:ForceOff()
	end

	-- 2) Cross-Unit Healer-CC Kill Window
	local healerCC = GetUnitCCCount("focus")
	if healerCC > 0 and hostileTarget then
		PvP.kwChain:SetScalar("healer_cc", 1)
		if UnitHealthPercent and PvP.curves.hurt55 then
			PvP.kwChain:SetScalar("target_hurt", UnitHealthPercent("target", false, PvP.curves.hurt55))
		else
			PvP.kwChain:SetScalar("target_hurt", 0)
		end
		BindSpellReady(PvP.kwChain, "burst_ready", ns.db.burstSpell, PvP.curves.cdReady)
		if C_LossOfControl and C_LossOfControl.GetActiveLossOfControlDuration then
			local ok, dur = pcall(C_LossOfControl.GetActiveLossOfControlDuration, "focus", 1)
			if ok then
				ApplyDurationBar(PvP.healerCCBar, dur)
			end
		end
	else
		PvP.kwChain:ForceOff()
		PvP.healerCCBar:SetValue(0)
	end

	-- 3) Nameplate Kill-Beacons
	for _, ov in pairs(plateOverlays) do
		local u = ov.unit
		if UnitExists(u) and UnitCanAttack("player", u) and not UnitIsDead(u) then
			ov.box:Show()
			if UnitHealthPercent and PvP.curves.exec20 then
				ov.execBadge:SetAlpha(UnitHealthPercent(u, false, PvP.curves.exec20))
			end
			local cc = GetUnitCCCount(u)
			if cc > 0 and C_LossOfControl and C_LossOfControl.GetActiveLossOfControlDuration then
				local ok, dur = pcall(C_LossOfControl.GetActiveLossOfControlDuration, u, 1)
				if ok then
					ApplyDurationBar(ov.ccBar, dur)
				end
			else
				ov.ccBar:SetValue(0)
			end
			if ov.purgeSlot and ov.purgeSlot.UpdateAllAuras then
				pcall(ov.purgeSlot.UpdateAllAuras, ov.purgeSlot)
			end
		else
			ov.box:Hide()
		end
	end
end

ns.UpdateAll = PvP.Update

ns.On("NAME_PLATE_UNIT_ADDED", function(unit)
	AttachNameplateBeacon(unit)
	PvP.Update()
end)

ns.On("NAME_PLATE_UNIT_REMOVED", function(unit)
	if C_NamePlate and C_NamePlate.GetNamePlateForUnit then
		local plate = C_NamePlate.GetNamePlateForUnit(unit)
		if plate and plateOverlays[plate] then
			plateOverlays[plate].box:Hide()
		end
	end
end)

local TICK_EVENTS = {
	"PLAYER_TARGET_CHANGED",
	"PLAYER_FOCUS_CHANGED",
	"UNIT_HEALTH",
	"UNIT_AURA",
	"UNIT_SPELLCAST_START",
	"UNIT_SPELLCAST_STOP",
	"UNIT_SPELLCAST_FAILED",
	"UNIT_SPELLCAST_INTERRUPTED",
	"UNIT_SPELLCAST_CHANNEL_START",
	"UNIT_SPELLCAST_CHANNEL_STOP",
	"SPELL_UPDATE_COOLDOWN",
	"LOSS_OF_CONTROL_ADDED",
	"LOSS_OF_CONTROL_UPDATE",
}

ns.On("PLAYER_LOGIN", function()
	PvP.Build()
	for i = 1, #TICK_EVENTS do
		ns.On(TICK_EVENTS[i], PvP.Update)
	end
	if C_Timer and C_Timer.NewTicker then
		PvP.ticker = C_Timer.NewTicker(0.10, PvP.Update)
	end
	PvP.Update()
	ns.Print("armed (/sixth kick <spellID> | burst <spellID> | lock)")
end)

SLASH_SIXTHSENSE1 = "/sixth"
SlashCmdList["SIXTHSENSE"] = function(msg)
	local cmd, arg = string.match(string.lower(msg or ""), "^(%S*)%s*(.*)$")
	local id = tonumber(arg)
	if cmd == "kick" and id then
		ns.db.kickSpell = id
		ns.Print("kick spellID set to " .. id)
	elseif cmd == "burst" and id then
		ns.db.burstSpell = id
		ns.Print("burst spellID set to " .. id)
	elseif cmd == "lock" then
		ns.db.locked = not ns.db.locked
		ns.Print("HUD " .. (ns.db.locked and "locked" or "unlocked"))
	else
		ns.Print("commands: /sixth kick <spellID> | burst <spellID> | lock")
	end
end
