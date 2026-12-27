local addonName, ns = ...

ns.name = addonName
ns.events = CreateFrame("Frame")
ns.handlers = {}

function ns.IsSecret(value)
	return type(issecretvalue) == "function" and issecretvalue(value)
end

function ns.On(event, fn)
	local list = ns.handlers[event]
	if not list then
		list = {}
		ns.handlers[event] = list
		ns.events:RegisterEvent(event)
	end
	list[#list + 1] = fn
end

function ns.Print(msg)
	if DEFAULT_CHAT_FRAME then
		DEFAULT_CHAT_FRAME:AddMessage("|cff38bdf8[ChronoPulse]|r " .. tostring(msg))
	end
end

ns.events:SetScript("OnEvent", function(_, event, ...)
	local list = ns.handlers[event]
	if not list then
		return
	end
	for i = 1, #list do
		list[i](...)
	end
end)

local DEFAULTS = {
	unit = "target",    -- "target" | "focus" | "player"
	mode = "takens",    -- "takens" (H(t-dt) vs H(t)) | "burn" (BossHP vs Mana)
	sampleRate = 0.25,  -- seconds per EKG tick
	lagSteps = 8,       -- 8 * 0.25s = 2.0s derivative / delay-embedding window
	locked = false,
	pos = { point = "CENTER", x = 0, y = 120 },
}

ns.On("ADDON_LOADED", function(loadedName)
	if loadedName ~= addonName then
		return
	end
	ChronoPulseDB = ChronoPulseDB or {}
	for k, v in pairs(DEFAULTS) do
		if ChronoPulseDB[k] == nil then
			ChronoPulseDB[k] = v
		end
	end
	ns.db = ChronoPulseDB
end)
