local addonName, ns = ...

ns.name = addonName
ns.events = CreateFrame("Frame")
ns.handlers = {}
ns.restrictions = {}
ns.deferredQueue = {}

local RESTRICTION_KEYS = {
	"Combat",
	"Encounter",
	"ChallengeMode",
	"PvPMatch",
	"Map",
	"Chat",
}

-- Class-specific defaults for dispel filtering, click-cast heals, and priority rules.
ns.CLASS_PROFILES = {
	PRIEST = {
		role = "healer",
		powerType = 0, -- Mana
		dispelTypes = { Magic = true, Disease = true },
		rightClickSpell = "Flash Heal",
		shiftRightSpell = "Dispel Magic",
		kickSpell = 15487,      -- Silence
		defensiveSpell = 17,    -- Power Word: Shield
		executeSpell = 32379,   -- Shadow Word: Death
		dotSpell = 589,         -- Shadow Word: Pain
		fillerSpell = 585,      -- Smite
	},
	PALADIN = {
		role = "healer",
		powerType = 0,
		dispelTypes = { Magic = true, Poison = true, Disease = true },
		rightClickSpell = "Flash of Light",
		shiftRightSpell = "Cleanse",
		kickSpell = 853,        -- Hammer of Justice
		defensiveSpell = 642,   -- Divine Shield
		executeSpell = 24275,   -- Hammer of Wrath
		dotSpell = 20165,       -- Judgement / seal slot
		fillerSpell = 20271,    -- Judgement
	},
	SHAMAN = {
		role = "healer",
		powerType = 0,
		dispelTypes = { Poison = true, Disease = true },
		rightClickSpell = "Lesser Healing Wave",
		shiftRightSpell = "Cure Poison",
		kickSpell = 8042,       -- Earth Shock
		defensiveSpell = 30823, -- Shamanistic Rage / defensive slot
		executeSpell = 8050,    -- Flame Shock
		dotSpell = 8050,        -- Flame Shock
		fillerSpell = 403,      -- Lightning Bolt
	},
	DRUID = {
		role = "healer",
		powerType = 0,
		dispelTypes = { Curse = true, Poison = true },
		rightClickSpell = "Rejuvenation",
		shiftRightSpell = "Remove Curse",
		kickSpell = 16979,      -- Feral Charge / Bash slot
		defensiveSpell = 22812, -- Barkskin
		executeSpell = 22568,   -- Ferocious Bite
		dotSpell = 8921,        -- Moonfire
		fillerSpell = 5176,     -- Wrath
	},
	MAGE = {
		role = "caster",
		powerType = 0,
		dispelTypes = { Curse = true },
		rightClickSpell = "Remove Lesser Curse",
		shiftRightSpell = "Arcane Intellect",
		kickSpell = 2139,       -- Counterspell
		defensiveSpell = 11426, -- Ice Barrier
		executeSpell = 2948,    -- Scorch
		dotSpell = 11366,       -- Pyroblast DoT
		fillerSpell = 133,      -- Fireball
	},
	WARLOCK = {
		role = "caster",
		powerType = 0,
		dispelTypes = {},
		rightClickSpell = "Soulstone",
		shiftRightSpell = "Unending Breath",
		kickSpell = 19647,      -- Spell Lock
		defensiveSpell = 6229,  -- Shadow Ward
		executeSpell = 17877,   -- Shadowburn
		dotSpell = 172,         -- Corruption
		fillerSpell = 686,      -- Shadow Bolt
	},
	WARRIOR = {
		role = "melee",
		powerType = 1, -- Rage
		dispelTypes = {},
		rightClickSpell = "Intervene",
		shiftRightSpell = "Taunt",
		kickSpell = 6552,       -- Pummel
		defensiveSpell = 871,   -- Shield Wall
		executeSpell = 5308,    -- Execute
		dotSpell = 772,         -- Rend
		fillerSpell = 1464,     -- Slam
	},
	ROGUE = {
		role = "melee",
		powerType = 3, -- Energy
		dispelTypes = {},
		rightClickSpell = "Tricks of the Trade",
		shiftRightSpell = "Blind",
		kickSpell = 1766,       -- Kick
		defensiveSpell = 5277,  -- Evasion
		executeSpell = 2098,    -- Eviscerate
		dotSpell = 1943,        -- Rupture
		fillerSpell = 1752,     -- Sinister Strike
	},
	HUNTER = {
		role = "caster",
		powerType = 0,
		dispelTypes = {},
		rightClickSpell = "Misdirection",
		shiftRightSpell = "Mend Pet",
		kickSpell = 19503,      -- Scatter Shot / Silencing Shot
		defensiveSpell = 19263, -- Deterrence
		executeSpell = 19434,   -- Aimed Shot
		dotSpell = 1978,        -- Serpent Sting
		fillerSpell = 3044,     -- Arcane Shot
	},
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

-- type() is safe on secret values; nil is never secret.
function ns.IsPresent(value)
	return type(value) ~= "nil"
end

function ns.GetPlayerProfile()
	local _, classFile = UnitClass("player")
	local override = ns.db and ns.db.classOverride
	local key = (override and ns.CLASS_PROFILES[override]) and override or classFile
	return ns.CLASS_PROFILES[key] or ns.CLASS_PROFILES.PRIEST, key or "PRIEST"
end

function ns.RunOutOfCombat(fn)
	if not InCombatLockdown() then
		fn()
	else
		ns.deferredQueue[#ns.deferredQueue + 1] = fn
	end
end

function ns.FlushDeferred()
	if InCombatLockdown() or #ns.deferredQueue == 0 then
		return
	end
	local queue = ns.deferredQueue
	ns.deferredQueue = {}
	for i = 1, #queue do
		queue[i]()
	end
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

function ns.IsRestricted()
	local r = ns.restrictions
	return r.Combat or r.Encounter or r.ChallengeMode or r.PvPMatch or InCombatLockdown()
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
		DEFAULT_CHAT_FRAME:AddMessage("|cff7fd8be[SpectreHUD]|r " .. tostring(msg))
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
	paceMode = "mana_vs_boss", -- "mana_vs_boss" | "duel_hp"
	locked = false,
	scale = 1.0,
	showTriage = true,
	showDamageMeter = true,
	classOverride = nil,
	pos = { point = "CENTER", x = 0, y = -160 },
}

local function RegisterSettingsPanel()
	if not (Settings and Settings.RegisterVerticalLayoutCategory and Settings.RegisterAddOnCategory) then
		return
	end
	local category = Settings.RegisterVerticalLayoutCategory("SpectreHUD")
	ns.settingsCategory = category

	if Settings.RegisterAddOnSetting and Settings.CreateCheckbox then
		local lockSetting = Settings.RegisterAddOnSetting(
			category, "SPECTRE_LOCKED", "locked", ns.db, "boolean", "Lock HUD Position", false
		)
		Settings.CreateCheckbox(category, lockSetting, "Prevent dragging SpectreHUD frames.")

		local triageSetting = Settings.RegisterAddOnSetting(
			category, "SPECTRE_TRIAGE", "showTriage", ns.db, "boolean", "Show Triage Grid", true
		)
		Settings.CreateCheckbox(category, triageSetting, "Display click-castable party urgency board.")
	end

	Settings.RegisterAddOnCategory(category)
end

ns.On("ADDON_LOADED", function(loadedName)
	if loadedName ~= addonName then
		return
	end
	SpectreHUDDB = SpectreHUDDB or {}
	for k, v in pairs(DEFAULTS) do
		if SpectreHUDDB[k] == nil then
			SpectreHUDDB[k] = v
		end
	end
	ns.db = SpectreHUDDB
	ns.RefreshRestrictions()
	RegisterSettingsPanel()
end)

ns.On("PLAYER_REGEN_ENABLED", function()
	ns.RefreshRestrictions()
	ns.FlushDeferred()
	if ns.OnStateDirty then
		ns.OnStateDirty()
	end
end)

ns.On("PLAYER_REGEN_DISABLED", function()
	ns.RefreshRestrictions()
	if ns.OnStateDirty then
		ns.OnStateDirty()
	end
end)

ns.On("ADDON_RESTRICTION_STATE_CHANGED", function()
	ns.RefreshRestrictions()
	if ns.OnStateDirty then
		ns.OnStateDirty()
	end
end)

-- Integrate cleanly with Blizzard Edit Mode without mutating protected EditMode state.
ns.On("PLAYER_LOGIN", function()
	if EventRegistry and EventRegistry.RegisterCallback then
		EventRegistry:RegisterCallback("EditMode.Enter", function()
			if ns.SetEditModeHighlight then
				ns.SetEditModeHighlight(true)
			end
		end, ns)
		EventRegistry:RegisterCallback("EditMode.Exit", function()
			if ns.SetEditModeHighlight then
				ns.SetEditModeHighlight(false)
			end
		end, ns)
	end
end)
