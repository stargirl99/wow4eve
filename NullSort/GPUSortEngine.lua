local _, ns = ...

-- GPU Secret-Value Sorting & Argmin Engine
--
-- Proves that min(H1..HN), max(H1..HN), argmin(H1..HN), and full pairwise
-- rank ordering of N opaque secret values can be computed purely in WoW's
-- StatusBar compositor with zero Lua comparisons or table.sort calls.
--
-- Core identity:
--   INVERT(x) = 1 - x via a C_CurveUtil Linear curve: (0 -> 1, 1 -> 0).
--   A reverse-filled opaque StatusBar with value (1 - H_j) covers [H_j, 1].
--   Stacking N such opaque masks creates the exact set union:
--       U_{j=1..N} [H_j, 1] = [min(H_1..H_N), 1].
--
-- From that single union follow three algorithms:
--   1. Exact min(H) bar: full [0, 1] bar underneath the mask union -> [0, min(H)].
--   2. Exact argmin(H) spotlight: per-unit 4px beacon anchored at [H_i - 4px, H_i]
--      underneath the mask union. Every unit with H_i > min(H) is erased; ONLY
--      the global minimum unit's beacon survives visible on screen.
--   3. Exact O(N^2) Rank Matrix: cell (i, j) masks H_i with H_j -> visible iff
--      H_i > H_j. Counting lit cells in row i gives unit i's exact rank (0 = #1 lowest).

local GPU = {}
ns.GPUSort = GPU

local MASK_BG = { 0.04, 0.05, 0.08 }

function GPU.CreateInvertCurve()
	if not (C_CurveUtil and C_CurveUtil.CreateCurve and Enum and Enum.LuaCurveType) then
		return nil
	end
	local c = C_CurveUtil.CreateCurve()
	c:SetType(Enum.LuaCurveType.Linear)
	c:AddPoint(0.0, 1.0)
	c:AddPoint(1.0, 0.0)
	return c
end

-- 1) Exact Global Min vs Global Max Spread Meter (Single-Target vs AoE Heal Detector).
function GPU.CreateMinMaxSpread(parent, count, width, height)
	local box = CreateFrame("Frame", nil, parent, "BackdropTemplate")
	box:SetSize(width, height)
	box:SetBackdrop({
		bgFile = "Interface\\Buttons\\WHITE8x8",
		edgeFile = "Interface\\Buttons\\WHITE8x8",
		edgeSize = 1,
	})
	box:SetBackdropColor(MASK_BG[1], MASK_BG[2], MASK_BG[3], 1.0)
	box:SetBackdropBorderColor(0.20, 0.26, 0.36, 1.0)

	local baseLevel = box:GetFrameLevel() + 1
	local railH = math.floor((height - 4) / 2)

	-- Top rail: GLOBAL MIN = [0, 1] crimson bar masked by U [H_j, 1] reverse bars.
	local minRail = CreateFrame("Frame", nil, box)
	minRail:SetSize(width - 2, railH)
	minRail:SetPoint("TOP", box, "TOP", 0, -1)

	local minBase = minRail:CreateTexture(nil, "ARTWORK")
	minBase:SetAllPoints(minRail)
	minBase:SetColorTexture(0.95, 0.20, 0.30, 1.0)

	local minMasks = {}
	for j = 1, count do
		local m = CreateFrame("StatusBar", nil, minRail)
		m:SetAllPoints(minRail)
		m:SetFrameLevel(baseLevel + 2)
		m:SetReverseFill(true)
		m:SetStatusBarTexture("Interface\\Buttons\\WHITE8x8")
		m:SetStatusBarColor(MASK_BG[1], MASK_BG[2], MASK_BG[3], 1.0)
		m:SetMinMaxValues(0, 1)
		m:SetValue(1)
		minMasks[j] = m
	end

	-- Bottom rail: GLOBAL MAX = U [0, H_j] forward emerald bars stacked together.
	local maxRail = CreateFrame("Frame", nil, box)
	maxRail:SetSize(width - 2, railH)
	maxRail:SetPoint("BOTTOM", box, "BOTTOM", 0, 1)

	local maxBars = {}
	for j = 1, count do
		local b = CreateFrame("StatusBar", nil, maxRail)
		b:SetAllPoints(maxRail)
		b:SetFrameLevel(baseLevel + 1)
		b:SetStatusBarTexture("Interface\\Buttons\\WHITE8x8")
		b:SetStatusBarColor(0.16, 0.82, 0.56, 1.0)
		b:SetMinMaxValues(0, 1)
		b:SetValue(0)
		maxBars[j] = b
	end

	local widget = {
		frame = box,
		minMasks = minMasks,
		maxBars = maxBars,
	}

	function widget:Update(secretHPs, secretInvs)
		for j = 1, #self.minMasks do
			self.minMasks[j]:SetValue(secretInvs[j] or 0)
			self.maxBars[j]:SetValue(secretHPs[j] or 0)
		end
	end

	return widget
end

-- 2) O(N) GPU Argmin Spotlight: erases every unit above min(H1..HN) so ONLY
-- the single lowest-HP unit's row keeps a glowing survivor beacon on screen.
function GPU.CreateArgminSpotlight(parent, labels, width, rowHeight)
	local n = #labels
	local labelW = 62
	local padLeft = 8
	local trackW = width - labelW - padLeft - 4
	local totalH = n * rowHeight + 4

	local box = CreateFrame("Frame", nil, parent, "BackdropTemplate")
	box:SetSize(width, totalH)
	box:SetBackdrop({
		bgFile = "Interface\\Buttons\\WHITE8x8",
		edgeFile = "Interface\\Buttons\\WHITE8x8",
		edgeSize = 1,
	})
	box:SetBackdropColor(MASK_BG[1], MASK_BG[2], MASK_BG[3], 1.0)
	box:SetBackdropBorderColor(0.20, 0.26, 0.36, 1.0)

	local baseLevel = box:GetFrameLevel() + 1

	local track = CreateFrame("Frame", nil, box)
	track:SetSize(trackW, totalH - 4)
	track:SetPoint("TOPRIGHT", box, "TOPRIGHT", -2, -2)

	local posBars = {}
	local rowLabels = {}

	-- Layer 1 (underneath): per-row invisible StatusBar(H_i) with a 4px neon beacon
	-- anchored right-aligned at [H_i * W - 4px, H_i * W].
	for i = 1, n do
		local yOff = -(i - 1) * rowHeight

		local lbl = box:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		lbl:SetPoint("TOPLEFT", box, "TOPLEFT", 6, yOff - 5)
		lbl:SetWidth(labelW - 6)
		lbl:SetJustifyH("LEFT")
		lbl:SetText(labels[i])
		rowLabels[i] = lbl

		local bar = CreateFrame("StatusBar", nil, track)
		bar:SetSize(trackW, rowHeight - 2)
		bar:SetPoint("TOPLEFT", track, "TOPLEFT", 0, yOff - 1)
		bar:SetFrameLevel(baseLevel + 1)
		bar:SetStatusBarTexture("Interface\\Buttons\\WHITE8x8")
		bar:SetStatusBarColor(0, 0, 0, 0)
		bar:SetMinMaxValues(0, 1)
		bar:SetValue(0)

		-- Glowing survivor beacon: only survives if H_i == min(H_1..H_N).
		local beacon = bar:CreateTexture(nil, "OVERLAY")
		beacon:SetSize(5, rowHeight - 4)
		beacon:SetColorTexture(1.0, 0.22, 0.34, 1.0)
		beacon:SetPoint("RIGHT", bar:GetStatusBarTexture(), "RIGHT", 0, 0)

		-- Horizontal glow bar stretching from 0..H_i (erased past min(H) by mask union).
		local trace = bar:CreateTexture(nil, "ARTWORK")
		trace:SetHeight(rowHeight - 6)
		trace:SetPoint("LEFT", bar, "LEFT", 0, 0)
		trace:SetPoint("RIGHT", bar:GetStatusBarTexture(), "RIGHT", 0, 0)
		trace:SetColorTexture(0.95, 0.22, 0.34, 0.22)

		posBars[i] = bar
	end

	-- Layer 2 (on top across ALL rows): N reverse-filled opaque masks covering U [H_j, 1].
	-- Any beacon with H_i > min(H) sits strictly inside [min(H), 1] and is erased.
	local masks = {}
	for j = 1, n do
		local m = CreateFrame("StatusBar", nil, track)
		m:SetAllPoints(track)
		m:SetFrameLevel(baseLevel + 10)
		m:SetReverseFill(true)
		m:SetStatusBarTexture("Interface\\Buttons\\WHITE8x8")
		m:SetStatusBarColor(MASK_BG[1], MASK_BG[2], MASK_BG[3], 1.0)
		m:SetMinMaxValues(0, 1)
		m:SetValue(1)
		masks[j] = m
	end

	local spotlight = {
		frame = box,
		posBars = posBars,
		masks = masks,
		rowLabels = rowLabels,
	}

	function spotlight:Update(secretHPs, secretInvs, names)
		for i = 1, #self.posBars do
			self.posBars[i]:SetValue(secretHPs[i] or 0)
			self.masks[i]:SetValue(secretInvs[i] or 0)
			if names and names[i] then
				self.rowLabels[i]:SetText(names[i])
			end
		end
	end

	return spotlight
end

-- 3) O(N^2) Parallel GPU Hardware Sorting Matrix.
-- Cell (i, j) renders max(0, H_i - H_j): lit iff unit j has strictly lower HP than unit i.
-- Number of lit cells in row i equals unit i's exact zero-based rank (0 = #1 lowest HP).
function GPU.CreateRankMatrix(parent, count, width, cellH)
	local gap = 2
	local labelW = 54
	local cellW = math.floor(((width - labelW - 4) - gap * (count - 1)) / count)
	local totalH = count * (cellH + gap) + 4

	local box = CreateFrame("Frame", nil, parent, "BackdropTemplate")
	box:SetSize(width, totalH)
	box:SetBackdrop({
		bgFile = "Interface\\Buttons\\WHITE8x8",
		edgeFile = "Interface\\Buttons\\WHITE8x8",
		edgeSize = 1,
	})
	box:SetBackdropColor(MASK_BG[1], MASK_BG[2], MASK_BG[3], 1.0)
	box:SetBackdropBorderColor(0.20, 0.26, 0.36, 1.0)

	local baseLevel = box:GetFrameLevel() + 1
	local cells = {}
	local rowLabels = {}

	for i = 1, count do
		cells[i] = {}
		local yOff = -(2 + (i - 1) * (cellH + gap))

		local lbl = box:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
		lbl:SetPoint("TOPLEFT", box, "TOPLEFT", 4, yOff - 2)
		lbl:SetWidth(labelW - 4)
		lbl:SetJustifyH("LEFT")
		lbl:SetText("U" .. i)
		rowLabels[i] = lbl

		for j = 1, count do
			local xOff = labelW + (j - 1) * (cellW + gap)
			local cell = CreateFrame("Frame", nil, box, "BackdropTemplate")
			cell:SetSize(cellW, cellH)
			cell:SetPoint("TOPLEFT", box, "TOPLEFT", xOff, yOff)
			cell:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8x8", edgeFile = "Interface\\Buttons\\WHITE8x8", edgeSize = 1 })
			cell:SetBackdropColor(0.06, 0.08, 0.12, 1.0)
			cell:SetBackdropBorderColor(0.15, 0.18, 0.26, 1.0)

			local valBar = CreateFrame("StatusBar", nil, cell)
			valBar:SetAllPoints(cell)
			valBar:SetFrameLevel(baseLevel + 1)
			valBar:SetStatusBarTexture("Interface\\Buttons\\WHITE8x8")
			valBar:SetStatusBarColor(0.94, 0.24, 0.36, 1.0)
			valBar:SetMinMaxValues(0, 1)
			valBar:SetValue(0)

			local maskBar = CreateFrame("StatusBar", nil, cell)
			maskBar:SetAllPoints(cell)
			maskBar:SetFrameLevel(baseLevel + 2)
			maskBar:SetStatusBarTexture("Interface\\Buttons\\WHITE8x8")
			maskBar:SetStatusBarColor(0.06, 0.08, 0.12, 1.0)
			maskBar:SetMinMaxValues(0, 1)
			maskBar:SetValue(0)

			cells[i][j] = { valBar = valBar, maskBar = maskBar }
		end
	end

	local matrix = {
		frame = box,
		cells = cells,
		rowLabels = rowLabels,
		count = count,
	}

	function matrix:Update(secretHPs, names)
		for i = 1, self.count do
			if names and names[i] then
				self.rowLabels[i]:SetText(names[i])
			end
			local hi = secretHPs[i] or 0
			for j = 1, self.count do
				local c = self.cells[i][j]
				if i == j then
					c.valBar:SetValue(0)
					c.maskBar:SetValue(0)
				else
					c.valBar:SetValue(hi)
					c.maskBar:SetValue(secretHPs[j] or 0)
				end
			end
		end
	end

	return matrix
end
