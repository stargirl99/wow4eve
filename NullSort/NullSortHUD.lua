local _, ns = ...

-- NullSort Main HUD
-- Runs O(N) GPU argmin/min/max and O(N^2) parallel sorting on either:
--   - Party allies (player, party1..4): instant lowest-HP heal target + AoE spread
--   - Visible enemy nameplates (1..5): instant lowest-HP kill target across the arena

local GPU = ns.GPUSort
local HUD = {}
ns.HUD = HUD

local SLOT_COUNT = 5
local PARTY_UNITS = { "player", "party1", "party2", "party3", "party4" }
local activePlates = {}

function HUD.Build()
	if HUD.root then
		return
	end

	HUD.invertCurve = GPU.CreateInvertCurve()

	local width = 340
	local innerW = width - 16
	local root = CreateFrame("Frame", "NullSortHUD", UIParent, "BackdropTemplate")
	root:SetSize(width, 286)
	local pos = (ns.db and ns.db.pos) or { point = "CENTER", x = 0, y = 0 }
	root:SetPoint(pos.point, UIParent, pos.point, pos.x, pos.y)
	root:SetBackdrop({
		bgFile = "Interface\\Buttons\\WHITE8x8",
		edgeFile = "Interface\\Buttons\\WHITE8x8",
		edgeSize = 1,
	})
	root:SetBackdropColor(0.03, 0.04, 0.06, 0.94)
	root:SetBackdropBorderColor(0.18, 0.34, 0.42, 1.0)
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

	local hdr = root:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	hdr:SetPoint("TOPLEFT", root, "TOPLEFT", 8, -6)
	hdr:SetText("NULLSORT // GPU SECRET SORTING NETWORK")

	local modeLbl = root:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	modeLbl:SetPoint("TOPRIGHT", root, "TOPRIGHT", -8, -6)
	modeLbl:SetText("PARTY")
	HUD.modeLbl = modeLbl

	local spreadLbl = root:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	spreadLbl:SetPoint("TOPLEFT", root, "TOPLEFT", 8, -22)
	spreadLbl:SetText("GLOBAL MIN [RED] vs GLOBAL MAX [GREEN]  (SPREAD)")

	HUD.spread = GPU.CreateMinMaxSpread(root, SLOT_COUNT, innerW, 24)
	HUD.spread.frame:SetPoint("TOP", root, "TOP", 0, -34)

	local argLbl = root:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	argLbl:SetPoint("TOPLEFT", root, "TOPLEFT", 8, -64)
	argLbl:SetText("O(N) ARGMIN SPOTLIGHT  [ONLY LOWEST-HP SURVIVES MASK]")

	HUD.spotlight = GPU.CreateArgminSpotlight(root, { "U1", "U2", "U3", "U4", "U5" }, innerW, 18)
	HUD.spotlight.frame:SetPoint("TOP", root, "TOP", 0, -76)

	local matLbl = root:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	matLbl:SetPoint("TOPLEFT", root, "TOPLEFT", 8, -176)
	matLbl:SetText("O(N^2) RANK MATRIX  [0 LIT = #1 LOWEST, 4 LIT = #5]")

	HUD.matrix = GPU.CreateRankMatrix(root, SLOT_COUNT, innerW, 15)
	HUD.matrix.frame:SetPoint("TOP", root, "TOP", 0, -188)
end

local function CollectUnits()
	local mode = (ns.db and ns.db.mode) or "party"
	if mode == "enemy" then
		local out = {}
		for u in pairs(activePlates) do
			if UnitExists(u) and UnitCanAttack("player", u) and not UnitIsDead(u) then
				out[#out + 1] = u
				if #out >= SLOT_COUNT then
					break
				end
			end
		end
		return out
	end
	return PARTY_UNITS
end

function HUD.Update()
	if not HUD.root or not UnitHealthPercent or not HUD.invertCurve then
		return
	end

	local mode = (ns.db and ns.db.mode) or "party"
	HUD.modeLbl:SetText(string.upper(mode))

	local units = CollectUnits()
	local secretHPs = {}
	local secretInvs = {}
	local names = {}

	for i = 1, SLOT_COUNT do
		local u = units[i]
		if u and UnitExists(u) and not UnitIsDead(u) then
			secretHPs[i] = UnitHealthPercent(u, false)
			secretInvs[i] = UnitHealthPercent(u, false, HUD.invertCurve)
			names[i] = UnitName(u) or string.upper(u)
		else
			-- Inactive slot uses HP = 1.0 (inv = 0.0) so it never wins argmin or masks real units.
			secretHPs[i] = 1.0
			secretInvs[i] = 0.0
			names[i] = "--"
		end
	end

	HUD.spread:Update(secretHPs, secretInvs)
	HUD.spotlight:Update(secretHPs, secretInvs, names)
	HUD.matrix:Update(secretHPs, names)
end

ns.On("NAME_PLATE_UNIT_ADDED", function(unit)
	activePlates[unit] = true
	HUD.Update()
end)

ns.On("NAME_PLATE_UNIT_REMOVED", function(unit)
	activePlates[unit] = nil
	HUD.Update()
end)

local EVENTS = {
	"UNIT_HEALTH",
	"UNIT_MAXHEALTH",
	"GROUP_ROSTER_UPDATE",
	"PLAYER_TARGET_CHANGED",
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
	ns.Print("ready (/nullsort mode <party|enemy> | lock)")
end)

SLASH_NULLSORT1 = "/nullsort"
SlashCmdList["NULLSORT"] = function(msg)
	local cmd, arg = string.match(string.lower(msg or ""), "^(%S*)%s*(.*)$")
	if cmd == "mode" and (arg == "party" or arg == "enemy") then
		ns.db.mode = arg
		HUD.Update()
		ns.Print("mode set to: " .. arg)
	elseif cmd == "lock" then
		ns.db.locked = not ns.db.locked
		ns.Print("HUD " .. (ns.db.locked and "locked" or "unlocked"))
	else
		ns.Print("commands: /nullsort mode <party|enemy> | lock")
	end
end
