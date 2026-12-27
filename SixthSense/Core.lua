local addonName, ns = ...

ns.name = addonName
ns.events = CreateFrame("Frame")
ns.handlers = {}
ns.restrictions = {}

local STEP = Enum and Enum.LuaCurveType and Enum.LuaCurveType.Step or 1

function ns.IsPresent(value)
	return type(value) ~= "nil"
end

function ns.CanAccess(value)
	if type(canaccessvalue) == "function" then
		return canaccessvalue(value)
	end
	if type(issecretvalue) == "function" then
		return not issecretvalue(value)
	end
	return true
end

function ns.RefreshRestrictions()
	if not (C_RestrictedActions and C_RestrictedActions.IsAddOnRestrictionActive and Enum and Enum.AddOnRestrictionType) then
		ns.restrictions.Combat = InCombatLockdown()
		return ns.restrictions
	end
	for _, key in ipairs({ "Combat", "Encounter", "ChallengeMode", "PvPMatch" }) do
		local enumVal = Enum.AddOnRestrictionType[key]
		if enumVal ~= nil then
			ns.restrictions[key] = C_RestrictedActions.IsAddOnRestrictionActive(enumVal)
		end
	end
	return ns.restrictions
end

function ns.IsSecretMode()
	local r = ns.restrictions
	return r.Combat or r.Encounter or r.ChallengeMode or r.PvPMatch or InCombatLockdown()
end

function ns.CurveLT(threshold)
	if not (C_CurveUtil and C_CurveUtil.CreateCurve) then
		return nil
	end
	local c = C_CurveUtil.CreateCurve()
	c:SetType(STEP)
	c:AddPoint(0.0, 1.0)
	c:AddPoint(threshold, 0.0)
	return c
end

function ns.CurveBand(lo, hi)
	if not (C_CurveUtil and C_CurveUtil.CreateCurve) then
		return nil
	end
	local c = C_CurveUtil.CreateCurve()
	c:SetType(STEP)
	if lo > 0.0 then
		c:AddPoint(0.0, 0.0)
	end
	c:AddPoint(lo, 1.0)
	if hi < 1.0 then
		c:AddPoint(hi, 0.0)
	end
	return c
end

function ns.CreateAndChain(parent, stageNames, frameLevel)
	local chain = { stages = {}, order = {} }
	local cur = parent
	for i = 1, #stageNames do
		local f = CreateFrame("Frame", nil, cur)
		f:SetAllPoints(parent)
		if frameLevel then
			f:SetFrameLevel(frameLevel)
		end
		if f.SetIgnoreParentAlpha then
			f:SetIgnoreParentAlpha(false)
		end
		f:SetAlpha(0)
		chain.stages[stageNames[i]] = f
		chain.order[i] = f
		cur = f
	end
	chain.leaf = cur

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
		DEFAULT_CHAT_FRAME:AddMessage("|cffff4d6d[SixthSense]|r " .. tostring(msg))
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
	kickSpell = 2139,   -- Counterspell (override via /sixth kick <spellID>)
	burstSpell = 12042, -- Burst CD (override via /sixth burst <spellID>)
	ambushSound = true,
	vignetteIntensity = 0.22,
	locked = false,
	pos = { point = "CENTER", x = 0, y = 180 },
}

ns.On("ADDON_LOADED", function(loadedName)
	if loadedName ~= addonName then
		return
	end
	SixthSenseDB = SixthSenseDB or {}
	for k, v in pairs(DEFAULTS) do
		if SixthSenseDB[k] == nil then
			SixthSenseDB[k] = v
		end
	end
	ns.db = SixthSenseDB
	ns.RefreshRestrictions()
end)

ns.On("ADDON_RESTRICTION_STATE_CHANGED", function()
	ns.RefreshRestrictions()
	if ns.UpdateAll then
		ns.UpdateAll()
	end
end)

ns.On("PLAYER_REGEN_DISABLED", function()
	ns.RefreshRestrictions()
	if ns.UpdateAll then
		ns.UpdateAll()
	end
end)

ns.On("PLAYER_REGEN_ENABLED", function()
	ns.RefreshRestrictions()
	if ns.UpdateAll then
		ns.UpdateAll()
	end
end)
