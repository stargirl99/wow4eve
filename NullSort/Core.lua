local addonName, ns = ...

ns.name = addonName
ns.events = CreateFrame("Frame")
ns.handlers = {}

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
		DEFAULT_CHAT_FRAME:AddMessage("|cff22d3ee[NullSort]|r " .. tostring(msg))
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
	mode = "party", -- "party" (lowest-HP ally) | "enemy" (lowest-HP enemy nameplate)
	locked = false,
	pos = { point = "CENTER", x = 0, y = 0 },
}

ns.On("ADDON_LOADED", function(loadedName)
	if loadedName ~= addonName then
		return
	end
	NullSortDB = NullSortDB or {}
	for k, v in pairs(DEFAULTS) do
		if NullSortDB[k] == nil then
			NullSortDB[k] = v
		end
	end
	ns.db = NullSortDB
end)
