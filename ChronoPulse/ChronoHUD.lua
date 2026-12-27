local _, ns = ...

-- ChronoPulse Main HUD
-- Wires the 24-sample secret ring buffer into:
--   1. Live Rolling EKG Waveform (6 seconds of secret HP history)
--   2. First-Derivative Velocity Bar (-dH/dt damage spikes vs +dH/dt heal surges)
--   3. Takens 2D Delay-Embedding Phase-Space Radar (H(t - 2s) vs H(t)) with 5-dot comet

local AC = ns.AnalogCalculus
local HUD = {}
ns.HUD = HUD

local SAMPLE_COUNT = 24
local TRAIL_DOTS = 5

function HUD.Build()
	if HUD.root then
		return
	end

	local root = CreateFrame("Frame", "ChronoPulseHUD", UIParent, "BackdropTemplate")
	root:SetSize(376, 198)
	local pos = (ns.db and ns.db.pos) or { point = "CENTER", x = 0, y = 120 }
	root:SetPoint(pos.point, UIParent, pos.point, pos.x, pos.y)
	root:SetBackdrop({
		bgFile = "Interface\\Buttons\\WHITE8x8",
		edgeFile = "Interface\\Buttons\\WHITE8x8",
		edgeSize = 1,
	})
	root:SetBackdropColor(0.03, 0.04, 0.06, 0.92)
	root:SetBackdropBorderColor(0.20, 0.28, 0.40, 1.0)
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

	local header = root:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	header:SetPoint("TOPLEFT", root, "TOPLEFT", 8, -6)
	header:SetText("CHRONOPULSE // ANALOG SECRET CALCULUS")
	HUD.header = header

	local modeTag = root:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	modeTag:SetPoint("TOPRIGHT", root, "TOPRIGHT", -8, -6)
	modeTag:SetText("TARGET | TAKENS")
	HUD.modeTag = modeTag

	-- Left column: EKG Oscilloscope (top) + Velocity Derivative Bar (bottom)
	local ekgLabel = root:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	ekgLabel:SetPoint("TOPLEFT", root, "TOPLEFT", 8, -22)
	ekgLabel:SetText("6s SECRET EKG WAVEFORM [H(t)]")

	HUD.ekg = AC.CreateEKGScope(root, SAMPLE_COUNT, 198, 102)
	HUD.ekg.frame:SetPoint("TOPLEFT", root, "TOPLEFT", 8, -34)

	local velLabel = root:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	velLabel:SetPoint("TOPLEFT", HUD.ekg.frame, "BOTTOMLEFT", 0, -8)
	velLabel:SetText("2s VELOCITY [-dH/dt SPIKE | +dH/dt HEAL]")

	HUD.velocity = AC.CreateVelocityBar(root, 198, 28)
	HUD.velocity.frame:SetPoint("TOPLEFT", HUD.ekg.frame, "BOTTOMLEFT", 0, -20)

	-- Right column: 2D Takens Delay-Embedding Phase-Space Plotter
	local phaseLabel = root:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	phaseLabel:SetPoint("TOPRIGHT", root, "TOPRIGHT", -8, -22)
	phaseLabel:SetText("PHASE [H(t-2s), H(t)]")
	HUD.phaseLabel = phaseLabel

	HUD.plotter = AC.CreatePhasePlotter(root, 152, TRAIL_DOTS)
	HUD.plotter.frame:SetPoint("TOPRIGHT", root, "TOPRIGHT", -8, -34)

	-- Ring buffers hold opaque secret samples (never inspected in Lua).
	HUD.hpRing = AC.CreateSecretRing(SAMPLE_COUNT + 16)
	HUD.powerRing = AC.CreateSecretRing(SAMPLE_COUNT + 16)
end

function HUD.ResetRings()
	if HUD.hpRing then
		HUD.hpRing:Clear()
		HUD.powerRing:Clear()
	end
	if HUD.ekg then
		HUD.ekg:Clear()
		HUD.velocity:Clear()
		HUD.plotter:Clear()
	end
end

function HUD.SampleTick()
	if not HUD.root or not UnitHealthPercent then
		return
	end

	local unit = (ns.db and ns.db.unit) or "target"
	local mode = (ns.db and ns.db.mode) or "takens"
	local lagSteps = (ns.db and ns.db.lagSteps) or 8

	HUD.modeTag:SetText(string.upper(unit) .. " | " .. string.upper(mode))

	if not UnitExists(unit) or UnitIsDead(unit) then
		HUD.ekg:Clear()
		HUD.velocity:Clear()
		HUD.plotter:Clear()
		return
	end

	local secretHP = UnitHealthPercent(unit, false)
	HUD.hpRing:Push(secretHP)

	local secretPwr = UnitPowerPercent and UnitPowerPercent("player", Enum and Enum.PowerType and Enum.PowerType.Mana or 0, false) or 0
	HUD.powerRing:Push(secretPwr)

	-- 1) Render 24-sample scrolling EKG waveform.
	HUD.ekg:RenderFromRing(HUD.hpRing, unit)

	-- 2) Render 2-second first derivative (-dH/dt damage spike / +dH/dt heal surge).
	HUD.velocity:SetDelta(HUD.hpRing:GetLag(lagSteps), HUD.hpRing:GetLag(0))

	-- 3) Render 5-dot 2D phase-space trajectory comet.
	if mode == "burn" then
		HUD.phaseLabel:SetText("BURN [BOSS HP, MANA]")
		for i = 1, TRAIL_DOTS do
			local tLag = (i - 1) * 2
			HUD.plotter:SetProbe(i, HUD.hpRing:GetLag(tLag), HUD.powerRing:GetLag(tLag))
		end
	else
		HUD.phaseLabel:SetText("PHASE [H(t-2s), H(t)]")
		for i = 1, TRAIL_DOTS do
			local tLag = (i - 1) * 2
			HUD.plotter:SetProbe(i, HUD.hpRing:GetLag(tLag + lagSteps), HUD.hpRing:GetLag(tLag))
		end
	end
end

ns.On("PLAYER_TARGET_CHANGED", function()
	if ns.db and ns.db.unit == "target" then
		HUD.ResetRings()
	end
end)

ns.On("PLAYER_FOCUS_CHANGED", function()
	if ns.db and ns.db.unit == "focus" then
		HUD.ResetRings()
	end
end)

ns.On("PLAYER_LOGIN", function()
	HUD.Build()
	local rate = (ns.db and ns.db.sampleRate) or 0.25
	if C_Timer and C_Timer.NewTicker then
		HUD.ticker = C_Timer.NewTicker(rate, HUD.SampleTick)
	end
	ns.Print("online (/chrono unit <target|focus|player> | mode <takens|burn> | lock)")
end)

SLASH_CHRONOPULSE1 = "/chrono"
SlashCmdList["CHRONOPULSE"] = function(msg)
	local cmd, arg = string.match(string.lower(msg or ""), "^(%S*)%s*(.*)$")
	if cmd == "unit" and (arg == "target" or arg == "focus" or arg == "player") then
		ns.db.unit = arg
		HUD.ResetRings()
		ns.Print("tracking unit: " .. arg)
	elseif cmd == "mode" and (arg == "takens" or arg == "burn") then
		ns.db.mode = arg
		ns.Print("phase plane mode: " .. arg)
	elseif cmd == "lock" then
		ns.db.locked = not ns.db.locked
		ns.Print("HUD " .. (ns.db.locked and "locked" or "unlocked"))
	else
		ns.Print("commands: /chrono unit <target|focus|player> | mode <takens|burn> | lock")
	end
end
