local _, ns = ...

-- GPU Compositor Primitives for Secret Values
-- Implements combinational logic AND two-secret geometric subtraction purely
-- inside WoW's C++ widget & curve pipeline:
--   1. Step/Band/Color curves (C_CurveUtil)
--   2. Parent-child alpha multiplication AND chains
--   3. Z-Order opaque Priority Multiplexer
--   4. Dual-Rail Masked StatusBar Subtractor: visually computes sign(A - B)
--      and |A - B| for two opaque secret fractions A, B in [0, 1] without
--      Lua ever reading or subtracting either value.

local C = {}
ns.Compositor = C

local STEP = Enum and Enum.LuaCurveType and Enum.LuaCurveType.Step or 1
local LINEAR = Enum and Enum.LuaCurveType and Enum.LuaCurveType.Linear or 0

C.BG_DARK = { 0.05, 0.06, 0.09 }

function C.CurveLT(threshold)
	local curve = C_CurveUtil.CreateCurve()
	curve:SetType(STEP)
	curve:AddPoint(0.0, 1.0)
	curve:AddPoint(threshold, 0.0)
	return curve
end

function C.CurveGTE(threshold)
	local curve = C_CurveUtil.CreateCurve()
	curve:SetType(STEP)
	curve:AddPoint(0.0, 0.0)
	curve:AddPoint(threshold, 1.0)
	return curve
end

function C.CurveBand(lo, hi)
	local curve = C_CurveUtil.CreateCurve()
	curve:SetType(STEP)
	if lo > 0.0 then
		curve:AddPoint(0.0, 0.0)
	end
	curve:AddPoint(lo, 1.0)
	if hi < 1.0 then
		curve:AddPoint(hi, 0.0)
	end
	return curve
end

function C.ColorBands(stops, isLinear)
	local curve = C_CurveUtil.CreateColorCurve()
	curve:SetType(isLinear and LINEAR or STEP)
	for i = 1, #stops do
		local s = stops[i]
		curve:AddPoint(s.at, CreateColor(s.r, s.g, s.b, s.a or 1.0))
	end
	return curve
end

function C.CreateAndChain(parent, stageNames, frameLevel)
	local chain = {
		root = nil,
		leaf = nil,
		stages = {},
		order = {},
	}
	local current = parent
	for i = 1, #stageNames do
		local stage = CreateFrame("Frame", nil, current)
		stage:SetAllPoints(parent)
		if frameLevel then
			stage:SetFrameLevel(frameLevel)
		end
		if stage.SetIgnoreParentAlpha then
			stage:SetIgnoreParentAlpha(false)
		end
		stage:SetAlpha(0)
		chain.stages[stageNames[i]] = stage
		chain.order[i] = stage
		if i == 1 then
			chain.root = stage
		end
		current = stage
	end
	chain.leaf = current

	function chain:SetScalar(name, secretAlpha)
		local s = self.stages[name]
		if s then
			s:SetAlpha(secretAlpha)
		end
	end

	function chain:SetBool(name, secretBool, invert)
		local s = self.stages[name]
		if not s then
			return
		end
		if s.SetAlphaFromBoolean then
			s:SetAlphaFromBoolean(secretBool, invert and 0 or 1, invert and 1 or 0)
		elseif ns.CanAccess(secretBool) then
			local v = secretBool and true or false
			if invert then
				v = not v
			end
			s:SetAlpha(v and 1 or 0)
		else
			s:SetAlpha(0)
		end
	end

	function chain:ForceOff()
		for i = 1, #self.order do
			self.order[i]:SetAlpha(0)
		end
	end

	return chain
end

-- Dual-Rail Masked StatusBar Subtractor (GPU Secret Subtraction: A - B).
--
-- Geometry for two secret normalized values A, B in [0, 1]:
--   Top rail (Surplus):
--     L+1: StatusBar filled to A in surplusColor
--     L+2: StatusBar filled to B in opaque maskColor
--     -> Visible colored segment is strictly [B, A], width = max(0, A - B).
--   Bottom rail (Deficit):
--     L+1: StatusBar filled to B in deficitColor
--     L+2: StatusBar filled to A in opaque maskColor
--     -> Visible colored segment is strictly [A, B], width = max(0, B - A).
--
-- At every frame, at most one rail displays color, giving both sign(A - B)
-- and exact visual magnitude |A - B|. Two spark needles anchored directly to
-- each StatusBar's fill texture track absolute positions of A and B C-side.
function C.CreateSecretSubtractor(parent, width, height, opts)
	opts = opts or {}
	local maskColor = opts.maskColor or C.BG_DARK
	local surplusColor = opts.surplusColor or { 0.16, 0.84, 0.56 }
	local deficitColor = opts.deficitColor or { 0.94, 0.22, 0.30 }
	local baseLevel = opts.frameLevel or (parent:GetFrameLevel() + 2)

	local container = CreateFrame("Frame", nil, parent, "BackdropTemplate")
	container:SetSize(width, height)
	container:SetBackdrop({
		bgFile = "Interface\\Buttons\\WHITE8x8",
		edgeFile = "Interface\\Buttons\\WHITE8x8",
		edgeSize = 1,
	})
	container:SetBackdropColor(maskColor[1], maskColor[2], maskColor[3], 1.0)
	container:SetBackdropBorderColor(0.22, 0.25, 0.34, 1.0)

	local railH = math.floor((height - 4) / 2)

	local function MakeRail(anchorPoint, yOff, fillColor)
		local rail = CreateFrame("Frame", nil, container)
		rail:SetSize(width - 2, railH)
		rail:SetPoint(anchorPoint, container, anchorPoint, 0, yOff)

		local valueBar = CreateFrame("StatusBar", nil, rail)
		valueBar:SetAllPoints(rail)
		valueBar:SetFrameLevel(baseLevel + 1)
		valueBar:SetStatusBarTexture("Interface\\Buttons\\WHITE8x8")
		valueBar:SetStatusBarColor(fillColor[1], fillColor[2], fillColor[3], 1.0)
		valueBar:SetMinMaxValues(0, 1)
		valueBar:SetValue(0)

		-- Opaque mask bar erases [0, maskVal] so only max(0, val - maskVal) remains visible.
		local maskBar = CreateFrame("StatusBar", nil, rail)
		maskBar:SetAllPoints(rail)
		maskBar:SetFrameLevel(baseLevel + 2)
		maskBar:SetStatusBarTexture("Interface\\Buttons\\WHITE8x8")
		maskBar:SetStatusBarColor(maskColor[1], maskColor[2], maskColor[3], 1.0)
		maskBar:SetMinMaxValues(0, 1)
		maskBar:SetValue(0)

		return valueBar, maskBar
	end

	local topValA, topMaskB = MakeRail("TOP", -1, surplusColor)
	local botValB, botMaskA = MakeRail("BOTTOM", 1, deficitColor)

	-- Center hairline divider separating surplus (top) and deficit (bottom) rails.
	local divider = container:CreateTexture(nil, "OVERLAY")
	divider:SetHeight(1)
	divider:SetPoint("LEFT", container, "LEFT", 1, 0)
	divider:SetPoint("RIGHT", container, "RIGHT", -1, 0)
	divider:SetColorTexture(0.20, 0.22, 0.30, 0.9)

	-- Position needles anchored C-side to the moving right edge of each StatusBar fill.
	local sparkA = topValA:CreateTexture(nil, "OVERLAY")
	sparkA:SetSize(2, height - 2)
	sparkA:SetColorTexture(0.35, 0.92, 1.0, 0.95)
	sparkA:SetPoint("TOP", topValA:GetStatusBarTexture(), "TOPRIGHT", 0, 0)

	local sparkB = botValB:CreateTexture(nil, "OVERLAY")
	sparkB:SetSize(2, height - 2)
	sparkB:SetColorTexture(1.0, 0.78, 0.28, 0.95)
	sparkB:SetPoint("BOTTOM", botValB:GetStatusBarTexture(), "BOTTOMRIGHT", 0, 0)

	local subtractor = {
		frame = container,
		topValA = topValA,
		topMaskB = topMaskB,
		botValB = botValB,
		botMaskA = botMaskA,
		sparkA = sparkA,
		sparkB = sparkB,
	}

	function subtractor:SetValues(secretA, secretB)
		self.topValA:SetValue(secretA)
		self.topMaskB:SetValue(secretB)
		self.botValB:SetValue(secretB)
		self.botMaskA:SetValue(secretA)
	end

	function subtractor:Clear()
		self:SetValues(0, 0)
	end

	return subtractor
end

-- Z-Order Opaque Priority Multiplexer.
function C.CreatePriorityMux(parent, width, height, baseLevel)
	local mux = {
		frame = CreateFrame("Frame", nil, parent),
		rules = {},
		baseLevel = baseLevel or 30,
	}
	mux.frame:SetSize(width, height)
	mux.frame:SetPoint("CENTER", parent, "CENTER")

	function mux:AddRule(spec)
		local idx = #self.rules + 1
		local prio = spec.priority or idx
		local level = self.baseLevel + (100 - prio) * 4

		local chain = C.CreateAndChain(self.frame, spec.stages, level)

		local card = CreateFrame("Frame", nil, chain.leaf, "BackdropTemplate")
		card:SetAllPoints(self.frame)
		card:SetFrameLevel(level + 1)
		card:SetBackdrop({
			bgFile = "Interface\\Buttons\\WHITE8x8",
			edgeFile = "Interface\\Buttons\\WHITE8x8",
			edgeSize = 2,
		})
		local bg = spec.bgColor or { 0.06, 0.07, 0.11 }
		local border = spec.borderColor or { 0.75, 0.80, 0.90 }
		card:SetBackdropColor(bg[1], bg[2], bg[3], 1.0)
		card:SetBackdropBorderColor(border[1], border[2], border[3], 1.0)

		local icon = card:CreateTexture(nil, "ARTWORK")
		icon:SetSize(height - 10, height - 10)
		icon:SetPoint("LEFT", card, "LEFT", 5, 0)
		icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
		icon:SetTexture(spec.icon or 134400)

		local title = card:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
		title:SetPoint("TOPLEFT", icon, "TOPRIGHT", 8, -2)
		title:SetJustifyH("LEFT")
		title:SetText(spec.label or ("RULE " .. idx))

		local sub = card:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
		sub:SetPoint("BOTTOMLEFT", icon, "BOTTOMRIGHT", 8, 5)
		sub:SetJustifyH("LEFT")
		sub:SetText(spec.sublabel or "")

		local timerBar = CreateFrame("StatusBar", nil, card)
		timerBar:SetHeight(3)
		timerBar:SetPoint("BOTTOMLEFT", card, "BOTTOMLEFT", 2, 2)
		timerBar:SetPoint("BOTTOMRIGHT", card, "BOTTOMRIGHT", -2, 2)
		timerBar:SetStatusBarTexture("Interface\\TargetingFrame\\UI-StatusBar")
		timerBar:SetStatusBarColor(border[1], border[2], border[3], 1.0)
		timerBar:SetMinMaxValues(0, 1)
		timerBar:SetValue(0)

		local rule = {
			id = spec.id,
			priority = prio,
			chain = chain,
			card = card,
			icon = icon,
			title = title,
			sub = sub,
			timerBar = timerBar,
			update = spec.update,
		}
		self.rules[idx] = rule
		return rule
	end

	function mux:EvaluateAll()
		for i = 1, #self.rules do
			local r = self.rules[i]
			if r.update then
				r.update(r)
			end
		end
	end

	return mux
end
