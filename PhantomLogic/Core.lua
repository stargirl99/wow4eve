local addonName, ns = ...

ns.name = addonName
ns.events = CreateFrame("Frame")
ns.handlers = {}
ns.restrictions = {}

local RESTRICTION_KEYS = {
	"Combat",
	"Encounter",
	"ChallengeMode",
	"PvPMatch",
	"Map",
	"Chat",
}

function ns.IsSecret(value)
	return type(issecretvalue) == "function" and issecretvalue(value)
end

function ns.CanAccess(value)
	if type(canaccessvalue) == "function" then
		return canaccessvalue(value)
	end
	return not ns.IsSecret(value)
end

-- type() remains safe on secret values; nil is never secret.
function ns.IsPresent(value)
	return type(value) ~= "nil"
end

function ns.RefreshRestrictions()
	if not (C_RestrictedActions and C_RestrictedActions.IsAddOnRestrictionActive and Enum and Enum.AddOnRestrictionType) then
		ns.restrictions.Combat = InCombatLockdown()
		return ns.restrictions
	end

	for i = 1, #RESTRICTION_KEYS do
		local key = RESTRICTION_KEYS[i]
		local enumVal = Enum.AddOnRestrictionType[key]
		if enumVal ~= nil then
			ns.restrictions[key] = C_RestrictedActions.IsAddOnRestrictionActive(enumVal)
		end
	end
	return ns.restrictions
end

function ns.IsAnyCombatRestrictionActive()
	local r = ns.restrictions
	return r.Combat or r.Encounter or r.ChallengeMode or r.PvPMatch or InCombatLockdown()
end

function ns.GetClientInfo()
	local version, build, _, tocVersion = GetBuildInfo()
	local preset = nil
	if C_GameRules and C_GameRules.GetForeverExperiencePreset then
		preset = C_GameRules.GetForeverExperiencePreset()
	end
	return {
		version = version,
		build = build,
		toc = tocVersion,
		projectID = WOW_PROJECT_ID,
		isCamelot = (WOW_PROJECT_CAMELOT ~= nil and WOW_PROJECT_ID == WOW_PROJECT_CAMELOT) or tocVersion == 16001,
		preset = preset,
	}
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
		DEFAULT_CHAT_FRAME:AddMessage("|cffb48ead[PhantomLogic]|r " .. tostring(msg))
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

ns.On("ADDON_LOADED", function(loadedName)
	if loadedName ~= addonName then
		return
	end
	PhantomLogicDB = PhantomLogicDB or {
		preset = "warrior",
		locked = false,
		scale = 1.0,
		pos = { point = "CENTER", x = 0, y = -140 },
	}
	ns.db = PhantomLogicDB
	ns.RefreshRestrictions()
end)

ns.On("ADDON_RESTRICTION_STATE_CHANGED", function()
	ns.RefreshRestrictions()
	if ns.OnRestrictionChanged then
		ns.OnRestrictionChanged(ns.restrictions)
	end
end)

ns.On("PLAYER_REGEN_DISABLED", function()
	ns.RefreshRestrictions()
	if ns.OnRestrictionChanged then
		ns.OnRestrictionChanged(ns.restrictions)
	end
end)

ns.On("PLAYER_REGEN_ENABLED", function()
	ns.RefreshRestrictions()
	if ns.OnRestrictionChanged then
		ns.OnRestrictionChanged(ns.restrictions)
	end
end)
