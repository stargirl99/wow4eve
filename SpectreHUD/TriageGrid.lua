local _, ns = ...

-- Module 3: Click-Castable Healer/Tank Triage Radar
-- Because WoW Forever forbids sorting units by secret HP, every unit cell runs
-- its own C++-evaluated urgency engine:
--   - Critical (<30% HP) crimson halo via CurveLT(0.30)
--   - Warning (30-60% HP) amber halo via CurveBand(0.30, 0.60)
--   - Class-aware Dispel Beacon via Blizzard_AuraContainer (includeDispelTypes)
--   - Crowd-Control countdown bar via C_LossOfControl (readable count + DurationObject)
--   - Click-castable SecureUnitButtonTemplate configured safely out of combat

local C = ns.Compositor
local TriageGrid = {}
ns.TriageGrid = TriageGrid

local UNITS = { "player", "party1", "party2", "party3", "party4", "focus" }

local function CreateDispelContainer(parent, unit, dispelTypes)
	if not next(dispelTypes) then
		return nil
	end
	if C_AddOns and C_AddOns.IsAddOnLoaded and not C_AddOns.IsAddOnLoaded("Blizzard_AuraContainer") then
		pcall(C_AddOns.LoadAddOn, "Blizzard_AuraContainer")
	end
	local ok, container = pcall(CreateFrame, "AuraContainer", nil, parent, "CustomAuraContainerTemplate")
	if not ok or not container then
		return nil
	end
	container:SetSize(16, 16)
	container:SetPoint("TOPRIGHT", parent, "TOPRIGHT", -3, -3)
	container:SetUnit(unit)
	container:AddAuraSlot("dispellable", "HARMFUL", {
		candidateFilters = {
			includeDispelTypes = dispelTypes,
		},
		initializeFrame = function(button)
			button:SetSize(16, 16)
			button:SetPoint("CENTER", container, "CENTER")
			if button.Icon then
				button.Icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
			end
		end,
	})
	return container
end

local function FormatAbsorb(unit)
	if not UnitGetTotalAbsorbs then
		return ""
	end
	local abs = UnitGetTotalAbsorbs(unit)
	if C_StringUtil and C_StringUtil.TruncateWhenZero and C_StringUtil.WrapString then
		return C_StringUtil.WrapString(C_StringUtil.TruncateWhenZero(abs), "+", "")
	end
	return ""
end

function TriageGrid.Build(parent, width, yOffset, profile)
	local cols = 3
	local gap = 4
	local cellW = math.floor((width - gap * (cols - 1)) / cols)
	local cellH = 42
	local rows = math.ceil(#UNITS / cols)
	local totalH = 16 + rows * cellH + (rows - 1) * gap

	local container = CreateFrame("Frame", nil, parent)
	container:SetSize(width, totalH)
	container:SetPoint("TOP", parent, "TOP", 0, yOffset)

	local header = container:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	header:SetPoint("TOPLEFT", container, "TOPLEFT", 0, 0)
	header:SetText("TRIAGE RADAR  [L-CLK TARGET / R-CLK " .. string.upper(profile.rightClickSpell) .. "]")

	local critCurve = C_CurveUtil and C_CurveUtil.CreateCurve and C.CurveLT(0.30) or nil
	local warnCurve = C_CurveUtil and C_CurveUtil.CreateCurve and C.CurveBand(0.30, 0.60) or nil
	local hpColorCurve = C_CurveUtil and C_CurveUtil.CreateColorCurve and C.ColorBands({
		{ at = 0.00, r = 0.90, g = 0.16, b = 0.24 },
		{ at = 0.30, r = 0.94, g = 0.60, b = 0.14 },
		{ at = 0.60, r = 0.20, g = 0.74, b = 0.52 },
	}, false) or nil

	local cells = {}

	for i = 1, #UNITS do
		local unit = UNITS[i]
		local col = (i - 1) % cols
		local row = math.floor((i - 1) / cols)

		-- SecureUnitButtonTemplate enables real click-casting during combat lockdown.
		local btn = CreateFrame("Button", "SpectreTriage_" .. unit, container, "SecureUnitButtonTemplate,BackdropTemplate")
		btn:SetSize(cellW, cellH)
		btn:SetPoint("TOPLEFT", container, "TOPLEFT", col * (cellW + gap), -(16 + row * (cellH + gap)))
		btn:RegisterForClicks("AnyUp")
		btn:SetBackdrop({
			bgFile = "Interface\\Buttons\\WHITE8x8",
			edgeFile = "Interface\\Buttons\\WHITE8x8",
			edgeSize = 1,
		})
		btn:SetBackdropColor(0.06, 0.07, 0.10, 0.95)
		btn:SetBackdropBorderColor(0.20, 0.22, 0.30, 1.0)

		-- Configure secure attributes safely out of combat.
		ns.RunOutOfCombat(function()
			btn:SetAttribute("unit", unit)
			btn:SetAttribute("type1", "target")
			btn:SetAttribute("type2", "spell")
			btn:SetAttribute("spell2", profile.rightClickSpell)
			btn:SetAttribute("shift-type2", "spell")
			btn:SetAttribute("shift-spell2", profile.shiftRightSpell)
		end)

		local hpBar = CreateFrame("StatusBar", nil, btn)
		hpBar:SetPoint("TOPLEFT", btn, "TOPLEFT", 2, -2)
		hpBar:SetPoint("BOTTOMRIGHT", btn, "BOTTOMRIGHT", -2, 8)
		hpBar:SetStatusBarTexture("Interface\\TargetingFrame\\UI-StatusBar")
		hpBar:SetMinMaxValues(0, 1)
		hpBar:SetValue(0)

		-- Loss-of-control countdown bar along the bottom 5px of each cell.
		local ccBar = CreateFrame("StatusBar", nil, btn)
		ccBar:SetHeight(5)
		ccBar:SetPoint("BOTTOMLEFT", btn, "BOTTOMLEFT", 2, 2)
		ccBar:SetPoint("BOTTOMRIGHT", btn, "BOTTOMRIGHT", -2, 2)
		ccBar:SetStatusBarTexture("Interface\\Buttons\\WHITE8x8")
		ccBar:SetStatusBarColor(0.86, 0.32, 0.96, 1.0)
		ccBar:SetMinMaxValues(0, 1)
		ccBar:SetValue(0)

		-- Critical (<30%) & Warning (30-60%) border halos driven purely by step curves.
		local warnHalo = CreateFrame("Frame", nil, btn, "BackdropTemplate")
		warnHalo:SetAllPoints(btn)
		warnHalo:SetFrameLevel(btn:GetFrameLevel() + 3)
		warnHalo:SetBackdrop({ edgeFile = "Interface\\Buttons\\WHITE8x8", edgeSize = 2 })
		warnHalo:SetBackdropBorderColor(0.98, 0.68, 0.16, 1.0)
		warnHalo:SetAlpha(0)

		local critHalo = CreateFrame("Frame", nil, btn, "BackdropTemplate")
		critHalo:SetAllPoints(btn)
		critHalo:SetFrameLevel(btn:GetFrameLevel() + 4)
		critHalo:SetBackdrop({ edgeFile = "Interface\\Buttons\\WHITE8x8", edgeSize = 2 })
		critHalo:SetBackdropBorderColor(1.00, 0.14, 0.24, 1.0)
		critHalo:SetAlpha(0)

		local unitLabel = hpBar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		unitLabel:SetPoint("TOPLEFT", hpBar, "TOPLEFT", 3, -2)
		unitLabel:SetJustifyH("LEFT")
		unitLabel:SetText(string.upper(unit))

		local pctText = hpBar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		pctText:SetPoint("BOTTOMLEFT", hpBar, "BOTTOMLEFT", 3, 2)
		pctText:SetText("--")

		local ccTag = hpBar:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
		ccTag:SetPoint("BOTTOMRIGHT", hpBar, "BOTTOMRIGHT", -3, 2)
		ccTag:SetText("")

		local dispelSlot = CreateDispelContainer(btn, unit, profile.dispelTypes)
		local healCalc = CreateUnitHealPredictionCalculator and CreateUnitHealPredictionCalculator() or nil

		cells[i] = {
			unit = unit,
			btn = btn,
			hpBar = hpBar,
			ccBar = ccBar,
			warnHalo = warnHalo,
			critHalo = critHalo,
			unitLabel = unitLabel,
			pctText = pctText,
			ccTag = ccTag,
			dispelSlot = dispelSlot,
			healCalc = healCalc,
		}
	end

	local grid = {
		container = container,
		cells = cells,
		critCurve = critCurve,
		warnCurve = warnCurve,
		hpColorCurve = hpColorCurve,
	}

	function grid:UpdateAll()
		for i = 1, #self.cells do
			local cell = self.cells[i]
			local u = cell.unit
			if UnitExists(u) then
				cell.btn:SetAlpha(1.0)
				cell.unitLabel:SetText(UnitName(u) or string.upper(u))

				cell.hpBar:SetMinMaxValues(0, UnitHealthMax(u))
				cell.hpBar:SetValue(UnitHealth(u))

				if UnitHealthPercent then
					if self.hpColorCurve then
						local col = UnitHealthPercent(u, false, self.hpColorCurve)
						if col and col.GetRGB then
							cell.hpBar:SetStatusBarColor(col:GetRGB())
						end
					end
					if self.critCurve then
						cell.critHalo:SetAlpha(UnitHealthPercent(u, false, self.critCurve))
					end
					if self.warnCurve then
						cell.warnHalo:SetAlpha(UnitHealthPercent(u, false, self.warnCurve))
					end
					if CurveConstants and CurveConstants.ScaleTo100 then
						local pct = UnitHealthPercent(u, true, CurveConstants.ScaleTo100)
						cell.pctText:SetFormattedText("%.0f%% %s", pct, FormatAbsorb(u))
					end
				end

				if cell.healCalc and UnitGetDetailedHealPrediction then
					pcall(UnitGetDetailedHealPrediction, u, "player", cell.healCalc)
				end

				-- C_LossOfControl count is readable in combat on Forever; duration renders C-side.
				local ccCount = 0
				if C_LossOfControl and C_LossOfControl.GetActiveLossOfControlDataCountByUnit then
					local ok, count = pcall(C_LossOfControl.GetActiveLossOfControlDataCountByUnit, u)
					if ok and type(count) == "number" then
						ccCount = count
					end
				end
				if ccCount > 0 then
					cell.ccTag:SetText("|cffdf66ffCC:" .. ccCount .. "|r")
					if C_LossOfControl.GetActiveLossOfControlDuration and cell.ccBar.SetTimerDuration then
						local ok, dur = pcall(C_LossOfControl.GetActiveLossOfControlDuration, u, 1)
						if ok and dur and Enum and Enum.StatusBarInterpolation and Enum.StatusBarTimerDirection then
							cell.ccBar:SetTimerDuration(
								dur,
								Enum.StatusBarInterpolation.Immediate,
								Enum.StatusBarTimerDirection.RemainingTime
							)
						end
					end
				else
					cell.ccTag:SetText("")
					cell.ccBar:SetMinMaxValues(0, 1)
					cell.ccBar:SetValue(0)
				end

				if cell.dispelSlot and cell.dispelSlot.UpdateAllAuras then
					pcall(cell.dispelSlot.UpdateAllAuras, cell.dispelSlot)
				end
			else
				cell.btn:SetAlpha(0.28)
				cell.hpBar:SetMinMaxValues(0, 1)
				cell.hpBar:SetValue(0)
				cell.critHalo:SetAlpha(0)
				cell.warnHalo:SetAlpha(0)
				cell.pctText:SetText("--")
				cell.ccTag:SetText("")
				cell.ccBar:SetValue(0)
			end
		end
	end

	return grid
end
