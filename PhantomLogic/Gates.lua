local _, ns = ...

-- Compositor Logic Circuit Engine
-- Compiles combinational logic (AND / NOT / OR / Band / Priority Mux) over
-- opaque secret values into WoW's frame graph. All threshold comparisons and
-- boolean multiplications execute C-side via C_CurveUtil and parent-child
-- effective alpha inheritance, with zero Lua branching on secret data.

local Gates = {}
ns.Gates = Gates

local STEP = Enum and Enum.LuaCurveType and Enum.LuaCurveType.Step or 1
local LINEAR = Enum and Enum.LuaCurveType and Enum.LuaCurveType.Linear or 0

-- Step comparator: outputs 1 when x < threshold, 0 when x >= threshold.
function Gates.CurveLT(threshold)
	local curve = C_CurveUtil.CreateCurve()
	curve:SetType(STEP)
	curve:AddPoint(0.0, 1.0)
	curve:AddPoint(threshold, 0.0)
	return curve
end

-- Step comparator: outputs 0 when x < threshold, 1 when x >= threshold.
function Gates.CurveGTE(threshold)
	local curve = C_CurveUtil.CreateCurve()
	curve:SetType(STEP)
	curve:AddPoint(0.0, 0.0)
	curve:AddPoint(threshold, 1.0)
	return curve
end

-- Interval detector: outputs 1 when lo <= x < hi, 0 otherwise.
function Gates.CurveBand(lo, hi)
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

-- Multi-band ColorCurve for phase tinting without Lua conditionals.
function Gates.ColorBands(stops, isLinear)
	local curve = C_CurveUtil.CreateColorCurve()
	curve:SetType(isLinear and LINEAR or STEP)
	for i = 1, #stops do
		local s = stops[i]
		curve:AddPoint(s.at, CreateColor(s.r, s.g, s.b, s.a or 1.0))
	end
	return curve
end

-- N-input AND gate built from nested parent-child frames.
-- Effective rendered alpha of leaf = product(stage[1..N]:GetAlpha()).
-- Because every stage takes {0, 1} from a C++ curve or SetAlphaFromBoolean,
-- the leaf is visible iff every predicate in the chain is true.
function Gates.CreateAndChain(parent, stageNames, frameLevel)
	local chain = {
		root = nil,
		leaf = nil,
		stages = {},
		order = {},
	}

	local current = parent
	for i = 1, #stageNames do
		local name = stageNames[i]
		local stage = CreateFrame("Frame", nil, current)
		stage:SetAllPoints(parent)
		if frameLevel then
			stage:SetFrameLevel(frameLevel)
		end
		-- Must inherit parent alpha; explicit false guards against template defaults.
		if stage.SetIgnoreParentAlpha then
			stage:SetIgnoreParentAlpha(false)
		end
		stage:SetAlpha(0)
		chain.stages[name] = stage
		chain.order[i] = stage
		if i == 1 then
			chain.root = stage
		end
		current = stage
	end

	chain.leaf = current

	function chain:SetScalar(stageName, secretAlpha)
		local stage = self.stages[stageName]
		if stage then
			stage:SetAlpha(secretAlpha)
		end
	end

	function chain:SetBool(stageName, secretBool, invert)
		local stage = self.stages[stageName]
		if not stage then
			return
		end
		if stage.SetAlphaFromBoolean then
			if invert then
				stage:SetAlphaFromBoolean(secretBool, 0, 1)
			else
				stage:SetAlphaFromBoolean(secretBool, 1, 0)
			end
		elseif ns.CanAccess(secretBool) then
			local truthy = secretBool and true or false
			if invert then
				truthy = not truthy
			end
			stage:SetAlpha(truthy and 1 or 0)
		else
			stage:SetAlpha(0)
		end
	end

	function chain:ForceOff()
		for i = 1, #self.order do
			self.order[i]:SetAlpha(0)
		end
	end

	return chain
end

-- Z-Order Priority Encoder (Priority Multiplexer).
-- Stacks K opaque rule cards at identical coordinates in descending FrameLevel.
-- Each card is gated by its own AndChain. The highest-priority card whose
-- C++ product evaluates to 1 physically occludes all lower-priority cards;
-- cards evaluating to 0 become fully transparent and fall through.
function Gates.CreatePriorityMux(parent, width, height, baseLevel)
	local mux = {
		frame = CreateFrame("Frame", nil, parent),
		rules = {},
		baseLevel = baseLevel or 20,
	}

	mux.frame:SetSize(width, height)
	mux.frame:SetPoint("CENTER", parent, "CENTER")

	function mux:AddRule(spec)
		local index = #self.rules + 1
		local priority = spec.priority or index
		-- Higher priority -> higher FrameLevel so its opaque card wins occlusion.
		local level = self.baseLevel + (100 - priority) * 4

		local chain = Gates.CreateAndChain(self.frame, spec.stages, level)

		local card = CreateFrame("Frame", nil, chain.leaf, "BackdropTemplate")
		card:SetAllPoints(self.frame)
		card:SetFrameLevel(level + 1)
		card:SetBackdrop({
			bgFile = "Interface\\Buttons\\WHITE8x8",
			edgeFile = "Interface\\Buttons\\WHITE8x8",
			edgeSize = 2,
		})
		-- Opaque background (alpha = 1) is mandatory for Z-order occlusion.
		local bg = spec.bgColor or { 0.06, 0.07, 0.10 }
		local border = spec.borderColor or { 0.85, 0.85, 0.90 }
		card:SetBackdropColor(bg[1], bg[2], bg[3], 1.0)
		card:SetBackdropBorderColor(border[1], border[2], border[3], 1.0)

		local icon = card:CreateTexture(nil, "ARTWORK")
		icon:SetSize(height - 12, height - 12)
		icon:SetPoint("LEFT", card, "LEFT", 6, 0)
		icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
		icon:SetTexture(spec.icon or 134400)

		local title = card:CreateFontString(nil, "OVERLAY", "GameFontHighlightLarge")
		title:SetPoint("TOPLEFT", icon, "TOPRIGHT", 10, -2)
		title:SetJustifyH("LEFT")
		title:SetText(spec.label or ("RULE " .. index))

		local sub = card:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
		sub:SetPoint("BOTTOMLEFT", icon, "BOTTOMRIGHT", 10, 4)
		sub:SetJustifyH("LEFT")
		sub:SetText(spec.sublabel or "")

		-- Timer bar rendered C-side via SetTimerDuration when a DurationObject exists.
		local timerBar = CreateFrame("StatusBar", nil, card)
		timerBar:SetHeight(4)
		timerBar:SetPoint("BOTTOMLEFT", card, "BOTTOMLEFT", 2, 2)
		timerBar:SetPoint("BOTTOMRIGHT", card, "BOTTOMRIGHT", -2, 2)
		timerBar:SetStatusBarTexture("Interface\\TargetingFrame\\UI-StatusBar")
		timerBar:SetStatusBarColor(border[1], border[2], border[3], 1.0)
		timerBar:SetMinMaxValues(0, 1)
		timerBar:SetValue(0)

		local rule = {
			id = spec.id,
			priority = priority,
			chain = chain,
			card = card,
			icon = icon,
			title = title,
			sub = sub,
			timerBar = timerBar,
			update = spec.update,
		}

		self.rules[index] = rule
		return rule
	end

	function mux:EvaluateAll()
		for i = 1, #self.rules do
			local rule = self.rules[i]
			if rule.update then
				rule.update(rule)
			end
		end
	end

	return mux
end

-- 1-to-N One-Hot Phase Decoder.
-- Takes N disjoint [lo, hi) bands and lights up exactly one indicator slice
-- from a single secret UnitHealthPercent / UnitPowerPercent call.
function Gates.CreateBandDecoder(parent, bands, width, height)
	local decoder = {
		frame = CreateFrame("Frame", nil, parent),
		slices = {},
	}
	decoder.frame:SetSize(width, height)

	local gap = 3
	local sliceW = (width - gap * (#bands - 1)) / #bands

	for i = 1, #bands do
		local b = bands[i]
		local slot = CreateFrame("Frame", nil, decoder.frame, "BackdropTemplate")
		slot:SetSize(sliceW, height)
		slot:SetPoint("LEFT", decoder.frame, "LEFT", (i - 1) * (sliceW + gap), 0)
		slot:SetBackdrop({
			bgFile = "Interface\\Buttons\\WHITE8x8",
			edgeFile = "Interface\\Buttons\\WHITE8x8",
			edgeSize = 1,
		})
		slot:SetBackdropColor(0.08, 0.08, 0.11, 0.85)
		slot:SetBackdropBorderColor(0.22, 0.24, 0.30, 0.9)

		-- Dim baseline label always visible.
		local dimLabel = slot:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
		dimLabel:SetPoint("CENTER")
		dimLabel:SetText(b.label)

		-- Active overlay driven strictly by the secret band curve (0 or 1).
		local lit = CreateFrame("Frame", nil, slot, "BackdropTemplate")
		lit:SetAllPoints(slot)
		lit:SetBackdrop({
			bgFile = "Interface\\Buttons\\WHITE8x8",
			edgeFile = "Interface\\Buttons\\WHITE8x8",
			edgeSize = 1,
		})
		lit:SetBackdropColor(b.color[1], b.color[2], b.color[3], 0.92)
		lit:SetBackdropBorderColor(1, 1, 1, 0.9)
		lit:SetAlpha(0)

		local litLabel = lit:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		litLabel:SetPoint("CENTER")
		litLabel:SetText(b.label)

		decoder.slices[i] = {
			band = b,
			curve = Gates.CurveBand(b.lo, b.hi),
			lit = lit,
		}
	end

	function decoder:UpdateFromUnitHealth(unit)
		if not UnitExists(unit) or UnitIsDead(unit) then
			for i = 1, #self.slices do
				self.slices[i].lit:SetAlpha(0)
			end
			return
		end

		for i = 1, #self.slices do
			local s = self.slices[i]
			if UnitHealthPercent then
				s.lit:SetAlpha(UnitHealthPercent(unit, false, s.curve))
			end
		end
	end

	return decoder
end
