local _, ns = ...

-- Module 1: GPU Additive-Blend Focus-Fire Counter ("Sniper Laser Radar")
--
-- Problem: In restricted PvP/combat, UnitIsUnit("nameplateNtarget", "player")
-- returns a secret boolean, so Lua cannot count how many enemies just swapped
-- onto you (count = count + 1 crashes).
--
-- Solution:
--   1. GPU Additive Secret Adder: stack N translucent crimson vignette frames
--      using BlendMode("ADD"), one per enemy nameplate slot. Each layer's
--      alpha is driven by SetAlphaFromBoolean(UnitIsUnit(u.."target", "player")).
--      The GPU sums all active layers: 1 enemy = faint red edge, 3 enemies =
--      bright warning, 5+ enemies = blinding focus-fire alarm.
--   2. Per-Slot Pip Strip: 10 pips that turn yellow when enemy i clicks you
--      and flash red when enemy i is BOTH targeting you AND casting a spell.
--   3. Open-World Hunter Mode: when restrictions are inactive (open world),
--      unwrapped UnitIsUnit triggers an immediate PlaySound ambush alert.

local Sniper = {}
ns.Sniper = Sniper

local MAX_SLOTS = 10
local activeNameplates = {} -- unitToken -> true
local alertedOpenWorld = {} -- unitToken -> timestamp

local function CreateEdgeVignetteLayer(parent, intensity)
	local holder = CreateFrame("Frame", nil, parent)
	holder:SetAllPoints(UIParent)
	holder:SetAlpha(0)

	local thickness = 28
	local edges = {
		{ "TOPLEFT", "TOPRIGHT", nil, thickness },
		{ "BOTTOMLEFT", "BOTTOMRIGHT", nil, thickness },
		{ "TOPLEFT", "BOTTOMLEFT", thickness, nil },
		{ "TOPRIGHT", "BOTTOMRIGHT", thickness, nil },
	}

	for i = 1, #edges do
		local e = edges[i]
		local tex = holder:CreateTexture(nil, "BACKGROUND")
		tex:SetPoint(e[1], holder, e[1])
		tex:SetPoint(e[2], holder, e[2])
		if e[3] then
			tex:SetWidth(e[3])
		end
		if e[4] then
			tex:SetHeight(e[4])
		end
		-- ADD blend mode sums overlapping enemy layers directly in the GPU.
		tex:SetBlendMode("ADD")
		tex:SetColorTexture(0.95, 0.10, 0.18, intensity)
	end

	return holder
end

function Sniper.Build(hudRoot, width, yOffset)
	local intensity = (ns.db and ns.db.vignetteIntensity) or 0.22

	local vignetteRoot = CreateFrame("Frame", "SixthSenseVignette", UIParent)
	vignetteRoot:SetAllPoints(UIParent)
	vignetteRoot:SetFrameStrata("BACKGROUND")

	local strip = CreateFrame("Frame", nil, hudRoot, "BackdropTemplate")
	strip:SetSize(width, 34)
	strip:SetPoint("TOP", hudRoot, "TOP", 0, yOffset)
	strip:SetBackdrop({
		bgFile = "Interface\\Buttons\\WHITE8x8",
		edgeFile = "Interface\\Buttons\\WHITE8x8",
		edgeSize = 1,
	})
	strip:SetBackdropColor(0.05, 0.05, 0.08, 0.95)
	strip:SetBackdropBorderColor(0.24, 0.20, 0.28, 1.0)

	local title = strip:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	title:SetPoint("TOPLEFT", strip, "TOPLEFT", 6, -3)
	title:SetText("INCOMING TARGET LOCKS  [YELLOW=TARGETED | RED=CASTING AT YOU]")

	local gap = 3
	local pipW = math.floor(((width - 12) - gap * (MAX_SLOTS - 1)) / MAX_SLOTS)
	local slots = {}

	for i = 1, MAX_SLOTS do
		local base = CreateFrame("Frame", nil, strip, "BackdropTemplate")
		base:SetSize(pipW, 14)
		base:SetPoint("BOTTOMLEFT", strip, "BOTTOMLEFT", 6 + (i - 1) * (pipW + gap), 4)
		base:SetBackdrop({
			bgFile = "Interface\\Buttons\\WHITE8x8",
			edgeFile = "Interface\\Buttons\\WHITE8x8",
			edgeSize = 1,
		})
		base:SetBackdropColor(0.10, 0.11, 0.15, 0.9)
		base:SetBackdropBorderColor(0.20, 0.22, 0.28, 1.0)

		-- Layer A: enemy i is targeting you (amber pip).
		local targetPip = CreateFrame("Frame", nil, base)
		targetPip:SetAllPoints(base)
		targetPip:SetAlpha(0)
		local targetTex = targetPip:CreateTexture(nil, "ARTWORK")
		targetTex:SetAllPoints(targetPip)
		targetTex:SetColorTexture(0.98, 0.72, 0.16, 0.95)

		-- Layer B: nested AND gate -> (targeting you) AND (casting/channeling).
		local castChain = ns.CreateAndChain(base, { "targeting_me", "casting" }, base:GetFrameLevel() + 3)
		local castTex = castChain.leaf:CreateTexture(nil, "OVERLAY")
		castTex:SetAllPoints(castChain.leaf)
		castTex:SetColorTexture(1.00, 0.14, 0.24, 1.0)

		-- Layer C: GPU ADD-blended screen-edge vignette slice for enemy i.
		local vignette = CreateEdgeVignetteLayer(vignetteRoot, intensity)

		slots[i] = {
			base = base,
			targetPip = targetPip,
			castChain = castChain,
			vignette = vignette,
		}
	end

	Sniper.strip = strip
	Sniper.slots = slots
	return Sniper
end

local function IsUnitCasting(unit)
	local name = UnitCastingInfo(unit)
	if ns.IsPresent(name) then
		return true
	end
	local cname = UnitChannelInfo(unit)
	return ns.IsPresent(cname)
end

function Sniper.Update()
	if not Sniper.slots then
		return
	end

	local hostileUnits = {}
	for unit in pairs(activeNameplates) do
		if UnitExists(unit) and UnitCanAttack("player", unit) and not UnitIsDead(unit) then
			hostileUnits[#hostileUnits + 1] = unit
		end
	end

	local secretMode = ns.IsSecretMode()
	local now = GetTime()

	for i = 1, MAX_SLOTS do
		local slot = Sniper.slots[i]
		local unit = hostileUnits[i]
		if unit then
			local targetingMe = UnitIsUnit(unit .. "target", "player")
			local casting = IsUnitCasting(unit)

			-- Secret-safe visual updates (works identically in restricted PvP & open world).
			if slot.targetPip.SetAlphaFromBoolean then
				slot.targetPip:SetAlphaFromBoolean(targetingMe, 1, 0)
				slot.vignette:SetAlphaFromBoolean(targetingMe, 1, 0)
			elseif ns.CanAccess(targetingMe) then
				local a = targetingMe and 1 or 0
				slot.targetPip:SetAlpha(a)
				slot.vignette:SetAlpha(a)
			end

			slot.castChain:SetBool("targeting_me", targetingMe, false)
			slot.castChain:SetScalar("casting", casting and 1 or 0)

			-- Open-World Hunter Mode: play real audio ping when restrictions are inactive.
			if not secretMode and ns.CanAccess(targetingMe) and targetingMe then
				local last = alertedOpenWorld[unit] or 0
				if (now - last) > 6.0 then
					alertedOpenWorld[unit] = now
					if ns.db and ns.db.ambushSound and PlaySound and SOUNDKIT and SOUNDKIT.RAID_WARNING then
						PlaySound(SOUNDKIT.RAID_WARNING)
					end
					local name = UnitName(unit) or "Hostile"
					ns.Print("AMBUSH LOCK: " .. tostring(name) .. " targeted you!")
				end
			end
		else
			slot.targetPip:SetAlpha(0)
			slot.vignette:SetAlpha(0)
			slot.castChain:ForceOff()
		end
	end
end

ns.On("NAME_PLATE_UNIT_ADDED", function(unit)
	activeNameplates[unit] = true
	Sniper.Update()
end)

ns.On("NAME_PLATE_UNIT_REMOVED", function(unit)
	activeNameplates[unit] = nil
	alertedOpenWorld[unit] = nil
	Sniper.Update()
end)

ns.On("UNIT_TARGET", function()
	Sniper.Update()
end)
