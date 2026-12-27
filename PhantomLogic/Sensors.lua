local _, ns = ...

-- Secret-Value Sensor Primitives
-- Every sensor outputs either a secret alpha in {0, 1} via a C_CurveUtil curve
-- or a secret boolean suitable for SetAlphaFromBoolean. None of these functions
-- branch on, compare, or perform Lua arithmetic on restricted values.

local Sensors = {}
ns.Sensors = Sensors

local Gates = ns.Gates

-- Reusable curves (allocated once; never mutated in combat).
Sensors.Curves = {}

function Sensors.InitCurves()
	if not (C_CurveUtil and C_CurveUtil.CreateCurve) then
		return
	end
	-- Cooldown ready: remaining duration <= 0.15s maps to alpha 1, > 0.15s maps to 0.
	Sensors.Curves.CooldownReady = Gates.CurveLT(0.15)
	-- Pandemic refresh window: remaining fraction < 30% maps to alpha 1.
	Sensors.Curves.Pandemic30 = Gates.CurveLT(0.30)
	-- Common HP / power step curves.
	Sensors.Curves.HP_LT_20 = Gates.CurveLT(0.20)
	Sensors.Curves.HP_LT_35 = Gates.CurveLT(0.35)
	Sensors.Curves.Power_GTE_20 = Gates.CurveGTE(0.20)
	Sensors.Curves.Power_GTE_35 = Gates.CurveGTE(0.35)

	-- Target health bar color gradient evaluated C-side.
	Sensors.Curves.HealthTint = Gates.ColorBands({
		{ at = 0.00, r = 0.95, g = 0.18, b = 0.25 },
		{ at = 0.20, r = 0.96, g = 0.55, b = 0.15 },
		{ at = 0.35, r = 0.25, g = 0.78, b = 0.95 },
		{ at = 0.80, r = 0.28, g = 0.88, b = 0.52 },
	}, false)
end

function Sensors.UnitHostileAlive(unit)
	return UnitExists(unit) and UnitCanAttack("player", unit) and not UnitIsDead(unit)
end

-- Drives a stage alpha from UnitHealthPercent through a step curve.
function Sensors.BindHealthCurve(chain, stageName, unit, curve, includePredicted)
	if not UnitExists(unit) or UnitIsDead(unit) or not UnitHealthPercent or not curve then
		chain:SetScalar(stageName, 0)
		return
	end
	chain:SetScalar(stageName, UnitHealthPercent(unit, includePredicted == true, curve))
end

-- Drives a stage alpha from UnitPowerPercent through a step curve.
function Sensors.BindPowerCurve(chain, stageName, unit, powerType, curve)
	if not UnitExists(unit) or not UnitPowerPercent or not curve then
		chain:SetScalar(stageName, 0)
		return
	end
	chain:SetScalar(stageName, UnitPowerPercent(unit, powerType, false, curve))
end

-- Drives a stage alpha to 1 when spellID is off cooldown (ignoring GCD).
-- Uses DurationObject:EvaluateRemainingDuration rather than raw start/duration math.
function Sensors.BindSpellReady(chain, stageName, spellID, timerBar)
	if not (C_Spell and C_Spell.GetSpellCooldownDuration and Sensors.Curves.CooldownReady) then
		chain:SetScalar(stageName, 0)
		return
	end
	local dur = C_Spell.GetSpellCooldownDuration(spellID, true)
	if not dur then
		chain:SetScalar(stageName, 1)
		return
	end
	if dur.EvaluateRemainingDuration then
		chain:SetScalar(stageName, dur:EvaluateRemainingDuration(Sensors.Curves.CooldownReady))
	else
		chain:SetScalar(stageName, 0)
	end
	-- StatusBar:SetTimerDuration avoids Cooldown:SetCooldown protection quirks on Forever.
	if timerBar and timerBar.SetTimerDuration and Enum and Enum.StatusBarInterpolation and Enum.StatusBarTimerDirection then
		timerBar:SetTimerDuration(
			dur,
			Enum.StatusBarInterpolation.Immediate,
			Enum.StatusBarTimerDirection.RemainingTime
		)
	end
end

-- Drives a stage alpha from C_Spell.IsSpellUsable (secret-safe boolean sink).
function Sensors.BindSpellUsable(chain, stageName, spellID)
	if not (C_Spell and C_Spell.IsSpellUsable) then
		chain:SetScalar(stageName, 1)
		return
	end
	local isUsable = C_Spell.IsSpellUsable(spellID)
	chain:SetBool(stageName, isUsable, false)
end

-- Drives two stages of an interrupt rule:
--   castStage: 1 iff unit is currently casting/channeling
--   kickableStage: 1 iff NOT notInterruptible (inverted secret boolean)
function Sensors.BindInterruptibleCast(chain, castStage, kickableStage, unit, timerBar)
	if not Sensors.UnitHostileAlive(unit) then
		chain:SetScalar(castStage, 0)
		chain:SetScalar(kickableStage, 0)
		return
	end

	local name, _, _, _, _, _, _, notInterruptible = UnitCastingInfo(unit)
	local dur = nil
	if ns.IsPresent(name) then
		dur = UnitCastingDuration and UnitCastingDuration(unit) or nil
	else
		name, _, _, _, _, _, notInterruptible = UnitChannelInfo(unit)
		if ns.IsPresent(name) then
			dur = UnitChannelDuration and UnitChannelDuration(unit) or nil
		end
	end

	if not ns.IsPresent(name) then
		chain:SetScalar(castStage, 0)
		chain:SetScalar(kickableStage, 0)
		return
	end

	chain:SetScalar(castStage, 1)
	-- Invert notInterruptible C-side: true -> alpha 0, false -> alpha 1.
	chain:SetBool(kickableStage, notInterruptible, true)

	if timerBar and dur and timerBar.SetTimerDuration and Enum and Enum.StatusBarInterpolation and Enum.StatusBarTimerDirection then
		timerBar:SetTimerDuration(
			dur,
			Enum.StatusBarInterpolation.Immediate,
			Enum.StatusBarTimerDirection.RemainingTime
		)
	end
end

-- Drives a stage alpha when a player-cast aura on unit enters its pandemic window (<30% left).
-- Falls back cleanly if aura instance IDs are restricted on the active build.
function Sensors.BindAuraPandemic(chain, stageName, unit, spellID, timerBar)
	if not (C_UnitAuras and C_UnitAuras.GetUnitAuraInstanceIDs and C_UnitAuras.GetAuraDuration and Sensors.Curves.Pandemic30) then
		chain:SetScalar(stageName, 0)
		return
	end
	if not Sensors.UnitHostileAlive(unit) then
		chain:SetScalar(stageName, 0)
		return
	end

	-- Protected call: RequiresUnitAuraAccess can throw in strict encounter contexts.
	local ok, auraData = pcall(C_UnitAuras.GetAuraDataBySpellName, unit, C_Spell.GetSpellName(spellID), "HARMFUL|PLAYER")
	if not ok or not auraData or not auraData.auraInstanceID then
		chain:SetScalar(stageName, 0)
		return
	end

	local dur = C_UnitAuras.GetAuraDuration(unit, auraData.auraInstanceID)
	if not dur then
		chain:SetScalar(stageName, 0)
		return
	end

	if dur.EvaluateRemainingPercent then
		chain:SetScalar(stageName, dur:EvaluateRemainingPercent(Sensors.Curves.Pandemic30))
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

-- Creates a native Blizzard_AuraContainer slot so C++ handles secret aura
-- matching, filtering, and duration rendering during combat lockdown.
function Sensors.CreateManagedAuraSlot(parent, unit, slotKey, filter, spellIDs)
	if C_AddOns and C_AddOns.IsAddOnLoaded and not C_AddOns.IsAddOnLoaded("Blizzard_AuraContainer") then
		pcall(C_AddOns.LoadAddOn, "Blizzard_AuraContainer")
	end

	local ok, container = pcall(CreateFrame, "AuraContainer", nil, parent, "CustomAuraContainerTemplate")
	if not ok or not container then
		return nil
	end

	container:SetAllPoints(parent)
	container:SetUnit(unit)

	local includeMap = {}
	for i = 1, #spellIDs do
		includeMap[spellIDs[i]] = true
	end

	container:AddAuraSlot(slotKey, filter, {
		candidateFilters = {
			includeSpellIDs = includeMap,
			isFromPlayerOrPlayerPet = true,
		},
		initializeFrame = function(button)
			button:SetSize(32, 32)
			button:SetPoint("CENTER", container, "CENTER")
			if button.Icon then
				button.Icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
			end
		end,
	})

	return container
end

-- Formats secret absorb values via C_StringUtil without Lua > 0 checks.
function Sensors.FormatSecretAbsorb(unit)
	if not UnitGetTotalAbsorbs then
		return ""
	end
	local absorbs = UnitGetTotalAbsorbs(unit)
	if C_StringUtil and C_StringUtil.TruncateWhenZero and C_StringUtil.WrapString then
		local nonZero = C_StringUtil.TruncateWhenZero(absorbs)
		return C_StringUtil.WrapString(nonZero, " [+", "]")
	end
	return ""
end

-- Pulls current-fight DPS/damage from C_DamageMeter without doing Lua math on totals.
function Sensors.BindLiveDamageMeter(fontString, statusBar)
	if not (C_DamageMeter and C_DamageMeter.IsDamageMeterAvailable and C_DamageMeter.IsDamageMeterAvailable()) then
		fontString:SetText("C_DamageMeter: unavailable")
		return
	end
	if not (Enum and Enum.DamageMeterSessionType and Enum.DamageMeterType) then
		return
	end

	local ok, session = pcall(
		C_DamageMeter.GetCombatSessionFromType,
		Enum.DamageMeterSessionType.CurrentFight,
		Enum.DamageMeterType.Dps
	)
	if not ok or not session or not session.combatSources then
		fontString:SetText("DPS: --")
		return
	end

	local maxAmt = session.maxAmount
	for i = 1, #session.combatSources do
		local src = session.combatSources[i]
		if src.isLocalPlayer then
			if statusBar and maxAmt then
				statusBar:SetMinMaxValues(0, maxAmt)
				statusBar:SetValue(src.totalAmount)
			end
			if AbbreviateNumbers then
				fontString:SetFormattedText("DPS: %s", AbbreviateNumbers(src.amountPerSecond or src.totalAmount))
			else
				fontString:SetFormattedText("DPS: %s", tostring(src.amountPerSecond or src.totalAmount))
			end
			return
		end
	end
end
