local _, ns = ...

-- Module 1: Kill-Pace Subtractor (Mana% vs Boss HP%, or PvP Duel Player HP% vs Target HP%)
-- Module 2: Cast-Race & Kick-Window Comparator (Player Cast vs Target Cast + Interrupt Gate)

local C = ns.Compositor
local PaceAndCast = {}
ns.PaceAndCast = PaceAndCast

local function ApplyDurationBar(bar, dur)
	if not bar then
		return
	end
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

local function BindDurationText(binding, dur)
	if not binding then
		return
	end
	if dur and binding.SetDuration then
		binding:SetDuration(dur)
		if binding.Enable then
			binding:Enable()
		end
	elseif binding.Disable then
		binding:Disable()
	end
end

local function QueryCastState(unit)
	if not UnitExists(unit) then
		return false, nil, nil
	end
	local name, _, _, _, _, _, _, notInterruptible = UnitCastingInfo(unit)
	if ns.IsPresent(name) then
		local dur = UnitCastingDuration and UnitCastingDuration(unit) or nil
		return true, notInterruptible, dur
	end
	name, _, _, _, _, _, notInterruptible = UnitChannelInfo(unit)
	if ns.IsPresent(name) then
		local dur = UnitChannelDuration and UnitChannelDuration(unit) or nil
		return true, notInterruptible, dur
	end
	return false, nil, nil
end

function PaceAndCast.Build(parent, width, yOffset)
	local panel = CreateFrame("Frame", nil, parent)
	panel:SetSize(width, 96)
	panel:SetPoint("TOP", parent, "TOP", 0, yOffset)

	-- 1) GPU Secret Subtractor: Kill-Pace / Duel Lead-Deficit
	local paceTitle = panel:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	paceTitle:SetPoint("TOPLEFT", panel, "TOPLEFT", 0, 0)
	paceTitle:SetText("KILL PACE  [MANA% - BOSS HP%]")

	local paceLegend = panel:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	paceLegend:SetPoint("TOPRIGHT", panel, "TOPRIGHT", 0, 0)
	paceLegend:SetText("|cff29d68fSURPLUS|r / |cfff0384dOOM LAG|r")

	local subtractor = C.CreateSecretSubtractor(panel, width, 24, {
		surplusColor = { 0.16, 0.84, 0.56 },
		deficitColor = { 0.94, 0.22, 0.30 },
		frameLevel = panel:GetFrameLevel() + 2,
	})
	subtractor.frame:SetPoint("TOP", panel, "TOP", 0, -14)

	-- 2) Cast-Race Comparator: synchronized remaining-time bars for player vs target
	local castHeader = panel:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	castHeader:SetPoint("TOPLEFT", subtractor.frame, "BOTTOMLEFT", 0, -8)
	castHeader:SetText("CAST RACE  [YOU vs TARGET]")

	local raceBox = CreateFrame("Frame", nil, panel, "BackdropTemplate")
	raceBox:SetSize(width, 38)
	raceBox:SetPoint("TOP", subtractor.frame, "BOTTOM", 0, -22)
	raceBox:SetBackdrop({
		bgFile = "Interface\\Buttons\\WHITE8x8",
		edgeFile = "Interface\\Buttons\\WHITE8x8",
		edgeSize = 1,
	})
	raceBox:SetBackdropColor(0.05, 0.06, 0.09, 0.96)
	raceBox:SetBackdropBorderColor(0.22, 0.25, 0.34, 1.0)

	-- Player cast track (top half, cyan)
	local playerCastBar = CreateFrame("StatusBar", nil, raceBox)
	playerCastBar:SetSize(width - 2, 16)
	playerCastBar:SetPoint("TOP", raceBox, "TOP", 0, -1)
	playerCastBar:SetStatusBarTexture("Interface\\TargetingFrame\\UI-StatusBar")
	playerCastBar:SetStatusBarColor(0.20, 0.72, 0.96, 0.92)
	playerCastBar:SetMinMaxValues(0, 1)
	playerCastBar:SetValue(0)

	local playerCastText = playerCastBar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	playerCastText:SetPoint("LEFT", playerCastBar, "LEFT", 4, 0)
	playerCastText:SetText("YOU")

	local playerCastTime = playerCastBar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	playerCastTime:SetPoint("RIGHT", playerCastBar, "RIGHT", -4, 0)
	playerCastTime:SetText("")

	-- Target cast track (bottom half, amber)
	local targetCastBar = CreateFrame("StatusBar", nil, raceBox)
	targetCastBar:SetSize(width - 2, 16)
	targetCastBar:SetPoint("BOTTOM", raceBox, "BOTTOM", 0, 1)
	targetCastBar:SetStatusBarTexture("Interface\\TargetingFrame\\UI-StatusBar")
	targetCastBar:SetStatusBarColor(0.95, 0.62, 0.16, 0.92)
	targetCastBar:SetMinMaxValues(0, 1)
	targetCastBar:SetValue(0)

	local targetCastText = targetCastBar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	targetCastText:SetPoint("LEFT", targetCastBar, "LEFT", 4, 0)
	targetCastText:SetText("TARGET")

	local targetCastTime = targetCastBar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	targetCastTime:SetPoint("RIGHT", targetCastBar, "RIGHT", -4, 0)
	targetCastTime:SetText("")

	-- Native engine-ticked duration text bindings when available.
	local playerBinding, targetBinding
	if C_DurationUtil and C_DurationUtil.CreateDurationTextBinding then
		playerBinding = C_DurationUtil.CreateDurationTextBinding()
		if playerBinding and playerBinding.SetFontString then
			playerBinding:SetFontString(playerCastTime)
		end
		targetBinding = C_DurationUtil.CreateDurationTextBinding()
		if targetBinding and targetBinding.SetFontString then
			targetBinding:SetFontString(targetCastTime)
		end
	end

	-- Kick-Window Gate overlaid on top of target cast track:
	-- Visible iff (Target Casting) AND (NOT notInterruptible) AND (Kick Off CD).
	local kickChain = C.CreateAndChain(targetCastBar, { "casting", "kickable", "kick_ready" }, targetCastBar:GetFrameLevel() + 5)
	local kickBanner = CreateFrame("Frame", nil, kickChain.leaf, "BackdropTemplate")
	kickBanner:SetAllPoints(targetCastBar)
	kickBanner:SetFrameLevel(targetCastBar:GetFrameLevel() + 6)
	kickBanner:SetBackdrop({
		bgFile = "Interface\\Buttons\\WHITE8x8",
		edgeFile = "Interface\\Buttons\\WHITE8x8",
		edgeSize = 1,
	})
	kickBanner:SetBackdropColor(0.88, 0.12, 0.22, 0.95)
	kickBanner:SetBackdropBorderColor(1.0, 0.85, 0.85, 1.0)

	local kickLabel = kickBanner:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	kickLabel:SetPoint("CENTER")
	kickLabel:SetText("INTERRUPT WINDOW OPEN")

	local cdReadyCurve = C_CurveUtil and C_CurveUtil.CreateCurve and C.CurveLT(0.15) or nil

	local widget = {
		panel = panel,
		paceTitle = paceTitle,
		paceLegend = paceLegend,
		subtractor = subtractor,
		playerCastBar = playerCastBar,
		targetCastBar = targetCastBar,
		playerBinding = playerBinding,
		targetBinding = targetBinding,
		kickChain = kickChain,
		cdReadyCurve = cdReadyCurve,
	}

	function widget:Update(profile)
		local mode = (ns.db and ns.db.paceMode) or "mana_vs_boss"
		local hasHostile = UnitExists("target") and UnitCanAttack("player", "target") and not UnitIsDead("target")

		if mode == "duel_hp" then
			self.paceTitle:SetText("DUEL ADVANTAGE  [YOU HP% - TARGET HP%]")
			self.paceLegend:SetText("|cff29d68fLEAD|r / |cfff0384dBEHIND|r")
			if hasHostile and UnitHealthPercent then
				self.subtractor:SetValues(
					UnitHealthPercent("player", false),
					UnitHealthPercent("target", false)
				)
			else
				self.subtractor:Clear()
			end
		else
			self.paceTitle:SetText("KILL PACE  [RESOURCE% - BOSS HP%]")
			self.paceLegend:SetText("|cff29d68fSURPLUS|r / |cfff0384dOOM LAG|r")
			if hasHostile and UnitPowerPercent and UnitHealthPercent then
				self.subtractor:SetValues(
					UnitPowerPercent("player", profile.powerType, false),
					UnitHealthPercent("target", false)
				)
			else
				self.subtractor:Clear()
			end
		end

		-- Cast race: player vs target
		local _, _, pDur = QueryCastState("player")
		ApplyDurationBar(self.playerCastBar, pDur)
		BindDurationText(self.playerBinding, pDur)

		local tCasting, tNotInt, tDur = QueryCastState("target")
		ApplyDurationBar(self.targetCastBar, tDur)
		BindDurationText(self.targetBinding, tDur)

		if tCasting and hasHostile then
			self.kickChain:SetScalar("casting", 1)
			self.kickChain:SetBool("kickable", tNotInt, true)
			if C_Spell and C_Spell.GetSpellCooldownDuration and self.cdReadyCurve then
				local kDur = C_Spell.GetSpellCooldownDuration(profile.kickSpell, true)
				if not kDur then
					self.kickChain:SetScalar("kick_ready", 1)
				elseif kDur.EvaluateRemainingDuration then
					self.kickChain:SetScalar("kick_ready", kDur:EvaluateRemainingDuration(self.cdReadyCurve))
				else
					self.kickChain:SetScalar("kick_ready", 0)
				end
			else
				self.kickChain:SetScalar("kick_ready", 0)
			end
		else
			self.kickChain:ForceOff()
		end
	end

	return widget
end
