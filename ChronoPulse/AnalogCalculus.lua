local _, ns = ...

-- Analog Calculus & 2D Phase-Space Primitives for Secret Values
--
-- Core invariants:
--   1. Secret values returned by UnitHealthPercent / UnitPowerPercent may be
--      stored as opaque values inside a ring buffer and forwarded to StatusBar
--      widgets later without Lua ever reading, comparing, or subtracting them.
--   2. First derivative (-dH/dt): feeding H(t - dt) and H(t) into two masked
--      StatusBar rails renders exact damage-loss velocity [H(t), H(t-dt)] and
--      recovery velocity [H(t-dt), H(t)] purely on the GPU.
--   3. 2D Phase-Space Plotter (Takens Delay Embedding): nesting a vertical
--      StatusBar(Y) inside a column frame anchored to a horizontal StatusBar(X)
--      fill texture positions a cursor dot at exact 2D coordinates (X, Y) using
--      standard single-parent anchoring.

local AC = {}
ns.AnalogCalculus = AC

local MASK_BG = { 0.04, 0.05, 0.08 }

-- Circular buffer storing opaque secret scalars across C_Timer ticks.
function AC.CreateSecretRing(capacity)
	local ring = {
		cap = capacity,
		buf = {},
		head = 0,
		count = 0,
	}

	function ring:Push(secretVal)
		self.head = (self.head % self.cap) + 1
		self.buf[self.head] = secretVal
		if self.count < self.cap then
			self.count = self.count + 1
		end
	end

	-- lag = 0 returns newest sample; lag = k returns sample k ticks ago.
	function ring:GetLag(lag)
		if self.count == 0 then
			return 0
		end
		local clamped = lag
		if clamped >= self.count then
			clamped = self.count - 1
		end
		local idx = ((self.head - 1 - clamped) % self.cap) + 1
		return self.buf[idx] or 0
	end

	function ring:Clear()
		self.buf = {}
		self.head = 0
		self.count = 0
	end

	return ring
end

-- 24-Sample Rolling EKG Oscilloscope built from vertical StatusBars.
function AC.CreateEKGScope(parent, sampleCount, width, height)
	local frame = CreateFrame("Frame", nil, parent, "BackdropTemplate")
	frame:SetSize(width, height)
	frame:SetBackdrop({
		bgFile = "Interface\\Buttons\\WHITE8x8",
		edgeFile = "Interface\\Buttons\\WHITE8x8",
		edgeSize = 1,
	})
	frame:SetBackdropColor(0.03, 0.04, 0.06, 0.96)
	frame:SetBackdropBorderColor(0.18, 0.24, 0.34, 1.0)

	local pad = 2
	local gap = 1
	local barW = math.floor(((width - pad * 2) - gap * (sampleCount - 1)) / sampleCount)
	local bars = {}

	local tintCurve = nil
	if C_CurveUtil and C_CurveUtil.CreateColorCurve and Enum and Enum.LuaCurveType then
		tintCurve = C_CurveUtil.CreateColorCurve()
		tintCurve:SetType(Enum.LuaCurveType.Linear)
		tintCurve:AddPoint(0.00, CreateColor(0.95, 0.16, 0.28, 1.0))
		tintCurve:AddPoint(0.35, CreateColor(0.96, 0.60, 0.16, 1.0))
		tintCurve:AddPoint(0.70, CreateColor(0.18, 0.80, 0.64, 1.0))
		tintCurve:AddPoint(1.00, CreateColor(0.24, 0.78, 0.96, 1.0))
	end

	for i = 1, sampleCount do
		local bar = CreateFrame("StatusBar", nil, frame)
		bar:SetSize(barW, height - pad * 2)
		bar:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", pad + (i - 1) * (barW + gap), pad)
		bar:SetOrientation("VERTICAL")
		bar:SetStatusBarTexture("Interface\\Buttons\\WHITE8x8")
		bar:SetMinMaxValues(0, 1)
		bar:SetValue(0)
		-- Older samples fade slightly to emphasize the newest leading edge on the right.
		local ageAlpha = 0.30 + 0.70 * (i / sampleCount)
		bar:SetAlpha(ageAlpha)

		-- Bright crest pixel anchored C-side to the top of each vertical column.
		local crest = bar:CreateTexture(nil, "OVERLAY")
		crest:SetSize(barW, 2)
		crest:SetColorTexture(0.85, 0.96, 1.0, 0.95)
		crest:SetPoint("BOTTOM", bar:GetStatusBarTexture(), "TOP", 0, 0)

		bars[i] = bar
	end

	local scope = {
		frame = frame,
		bars = bars,
		count = sampleCount,
		tintCurve = tintCurve,
	}

	function scope:RenderFromRing(ring, unit)
		for i = 1, self.count do
			-- Leftmost bar = oldest sample, rightmost bar = newest (lag 0).
			local lag = self.count - i
			local val = ring:GetLag(lag)
			local bar = self.bars[i]
			bar:SetValue(val)
			if i == self.count and self.tintCurve and unit and UnitExists(unit) and UnitHealthPercent then
				local col = UnitHealthPercent(unit, false, self.tintCurve)
				if col and col.GetRGB then
					bar:SetStatusBarColor(col:GetRGB())
				end
			else
				bar:SetStatusBarColor(0.20, 0.72, 0.88, 0.85)
			end
		end
	end

	function scope:Clear()
		for i = 1, self.count do
			self.bars[i]:SetValue(0)
		end
	end

	return scope
end

-- First-Derivative Velocity Bar: renders -dH/dt (damage spike) on top rail
-- and +dH/dt (heal surge) on bottom rail using masked StatusBars.
function AC.CreateVelocityBar(parent, width, height)
	local box = CreateFrame("Frame", nil, parent, "BackdropTemplate")
	box:SetSize(width, height)
	box:SetBackdrop({
		bgFile = "Interface\\Buttons\\WHITE8x8",
		edgeFile = "Interface\\Buttons\\WHITE8x8",
		edgeSize = 1,
	})
	box:SetBackdropColor(MASK_BG[1], MASK_BG[2], MASK_BG[3], 1.0)
	box:SetBackdropBorderColor(0.20, 0.24, 0.34, 1.0)

	local baseLevel = box:GetFrameLevel() + 1
	local railH = math.floor((height - 4) / 2)

	local function MakeMaskedRail(anchor, yOff, color)
		local rail = CreateFrame("Frame", nil, box)
		rail:SetSize(width - 2, railH)
		rail:SetPoint(anchor, box, anchor, 0, yOff)

		local valBar = CreateFrame("StatusBar", nil, rail)
		valBar:SetAllPoints(rail)
		valBar:SetFrameLevel(baseLevel + 1)
		valBar:SetStatusBarTexture("Interface\\Buttons\\WHITE8x8")
		valBar:SetStatusBarColor(color[1], color[2], color[3], 1.0)
		valBar:SetMinMaxValues(0, 1)
		valBar:SetValue(0)

		local maskBar = CreateFrame("StatusBar", nil, rail)
		maskBar:SetAllPoints(rail)
		maskBar:SetFrameLevel(baseLevel + 2)
		maskBar:SetStatusBarTexture("Interface\\Buttons\\WHITE8x8")
		maskBar:SetStatusBarColor(MASK_BG[1], MASK_BG[2], MASK_BG[3], 1.0)
		maskBar:SetMinMaxValues(0, 1)
		maskBar:SetValue(0)

		return valBar, maskBar
	end

	-- Top rail: damage velocity = max(0, H_prev - H_now) in crimson.
	local dmgVal, dmgMask = MakeMaskedRail("TOP", -1, { 0.96, 0.20, 0.30 })
	-- Bottom rail: heal velocity = max(0, H_now - H_prev) in emerald.
	local healVal, healMask = MakeMaskedRail("BOTTOM", 1, { 0.16, 0.86, 0.56 })

	local vel = {
		frame = box,
		dmgVal = dmgVal,
		dmgMask = dmgMask,
		healVal = healVal,
		healMask = healMask,
	}

	function vel:SetDelta(secretPrev, secretNow)
		self.dmgVal:SetValue(secretPrev)
		self.dmgMask:SetValue(secretNow)
		self.healVal:SetValue(secretNow)
		self.healMask:SetValue(secretPrev)
	end

	function vel:Clear()
		self:SetDelta(0, 0)
	end

	return vel
end

-- 2D Phase-Space Plotter with multi-point trajectory comet.
-- Plots (secretX, secretY) in [0,1]x[0,1] via nested orthogonal StatusBars:
--   Horizontal StatusBar(X) -> column Frame anchored to texX:RIGHT
--   -> Vertical StatusBar(Y) inside column -> Dot anchored to texY:TOP.
function AC.CreatePhasePlotter(parent, size, trailLength)
	local frame = CreateFrame("Frame", nil, parent, "BackdropTemplate")
	frame:SetSize(size, size)
	frame:SetBackdrop({
		bgFile = "Interface\\Buttons\\WHITE8x8",
		edgeFile = "Interface\\Buttons\\WHITE8x8",
		edgeSize = 1,
	})
	frame:SetBackdropColor(0.03, 0.04, 0.07, 0.98)
	frame:SetBackdropBorderColor(0.22, 0.28, 0.38, 1.0)
	if frame.SetClipsChildren then
		frame:SetClipsChildren(true)
	end

	-- Static reference zone bands:
	-- Bottom-right danger quadrant (low Y = low current HP, high X = high prior HP)
	-- marks severe negative slope / TTD < 2s crash territory.
	local lethalZone = frame:CreateTexture(nil, "BACKGROUND")
	lethalZone:SetSize(size * 0.65, size * 0.40)
	lethalZone:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -1, 1)
	lethalZone:SetColorTexture(0.75, 0.10, 0.18, 0.24)

	local recoverZone = frame:CreateTexture(nil, "BACKGROUND")
	recoverZone:SetSize(size * 0.50, size * 0.50)
	recoverZone:SetPoint("TOPLEFT", frame, "TOPLEFT", 1, -1)
	recoverZone:SetColorTexture(0.10, 0.65, 0.42, 0.14)

	-- Reference crosshairs at 50% X and 50% Y.
	local midV = frame:CreateTexture(nil, "BORDER")
	midV:SetSize(1, size)
	midV:SetPoint("CENTER", frame, "CENTER", 0, 0)
	midV:SetColorTexture(0.20, 0.25, 0.34, 0.45)

	local midH = frame:CreateTexture(nil, "BORDER")
	midH:SetSize(size, 1)
	midH:SetPoint("CENTER", frame, "CENTER", 0, 0)
	midH:SetColorTexture(0.20, 0.25, 0.34, 0.45)

	-- Diagonal y = x guide built from small stepped markers (stable slope = 0).
	for k = 1, 15 do
		local frac = k / 16
		local tick = frame:CreateTexture(nil, "BORDER")
		tick:SetSize(3, 3)
		tick:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", frac * size - 1, frac * size - 1)
		tick:SetColorTexture(0.35, 0.78, 0.95, 0.35)
	end

	-- Allocate N independent 2D cursor probes for a live trajectory comet trail.
	local probes = {}
	local n = trailLength or 5

	for i = 1, n do
		local isHead = (i == 1)
		local dotSize = isHead and 8 or math.max(3, 8 - i)

		local barX = CreateFrame("StatusBar", nil, frame)
		barX:SetAllPoints(frame)
		barX:SetStatusBarTexture("Interface\\Buttons\\WHITE8x8")
		barX:SetStatusBarColor(0, 0, 0, 0)
		barX:SetMinMaxValues(0, 1)
		barX:SetValue(0)

		-- Vertical column pinned horizontally to barX's leading edge.
		local col = CreateFrame("Frame", nil, frame)
		col:SetSize(dotSize, size)
		col:SetPoint("CENTER", barX:GetStatusBarTexture(), "RIGHT", 0, 0)

		local barY = CreateFrame("StatusBar", nil, col)
		barY:SetAllPoints(col)
		barY:SetOrientation("VERTICAL")
		barY:SetStatusBarTexture("Interface\\Buttons\\WHITE8x8")
		barY:SetStatusBarColor(0, 0, 0, 0)
		barY:SetMinMaxValues(0, 1)
		barY:SetValue(0)

		local dot = barY:CreateTexture(nil, "OVERLAY")
		dot:SetSize(dotSize, dotSize)
		if isHead then
			dot:SetColorTexture(1.0, 0.95, 0.35, 1.0)
		else
			local alpha = 0.75 * (1 - (i - 1) / n)
			dot:SetColorTexture(0.35, 0.88, 1.0, alpha)
		end
		dot:SetPoint("CENTER", barY:GetStatusBarTexture(), "TOP", 0, 0)

		probes[i] = { barX = barX, barY = barY, dot = dot }
	end

	local plotter = {
		frame = frame,
		probes = probes,
	}

	-- Sets probe index 1..N to secret (X, Y) coordinates in [0, 1].
	function plotter:SetProbe(index, secretX, secretY)
		local p = self.probes[index]
		if not p then
			return
		end
		p.barX:SetValue(secretX)
		p.barY:SetValue(secretY)
	end

	function plotter:Clear()
		for i = 1, #self.probes do
			self.probes[i].barX:SetValue(0)
			self.probes[i].barY:SetValue(0)
		end
	end

	return plotter
end
