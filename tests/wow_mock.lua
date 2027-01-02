-- Minimal WoW client globals so the addon loads under busted, plus a scriptable TSM_API and Baganator API.
-- Dumb tables, not a client; the real check is the in-game reload.
local M = {}

local function noop() end

local widgetMeta = {}

local function widget(w)
	w = setmetatable(w or {}, widgetMeta)
	function w:SetText(s)
		self._text = s
	end
	function w:GetText()
		return self._text
	end
	function w:SetTextColor(r, g, b)
		self._color = { r, g, b }
	end
	function w:CreateFontString()
		return widget()
	end
	function w:CreateTexture()
		return widget()
	end
	function w:HookScript(k, fn)
		self["_hook" .. k] = fn
	end
	return w
end
widgetMeta.__index = function()
	return noop
end
M.widget = widget

local function newFrame()
	local f = widget({ _events = {} })
	function f:RegisterEvent(e)
		self._events[e] = true
	end
	function f:RegisterUnitEvent(e)
		self._events[e] = true
	end
	function f:SetScript(k, fn)
		self["_" .. k] = fn
	end
	M.frames[#M.frames + 1] = f
	return f
end

function M.install()
	M.frames = {}
	M.clock = 1000
	M.chat = {}
	M.groups = {} -- itemString -> path
	M.prices = {} -- itemString -> post value
	M.dewins = {} -- itemString -> dewins value
	-- any other source -> itemString -> value; a vendor buys everything unless a test says otherwise
	M.sources = {
		vendorsell = setmetatable({}, {
			__index = function()
				return 41
			end,
		}),
	}
	M.debound = {} -- itemString -> debound value
	M.equipped = {} -- itemID -> worn
	M.sets = {} -- equipment set ID -> slot -> itemID
	M.classes = {} -- itemID -> item classID (2 weapon, 4 armor)
	M.name, M.surname = "Testchar", nil
	M.professions = { "Leatherworking", "Skinning" }
	M.combat = false
	M.widgets = {}
	M.refreshes = 0
	M.menus = {}
	M.popups = {}
	M.bags = { [0] = {} } -- bag -> slot -> { itemID, stackCount }
	M.cursorItem = false
	M.equippable = {} -- itemID -> true
	M.sendItems = {} -- attachment index -> { id, count }
	M.hooks = {} -- global function name -> post-hooks
	_G.CreateFrame = newFrame
	_G.hooksecurefunc = function(name, fn)
		M.hooks[name] = M.hooks[name] or {}
		table.insert(M.hooks[name], fn)
	end
	-- calls a hooked global the way the client would: the original (a no-op here), then the post-hooks
	M.call = function(name, ...)
		for _, fn in ipairs(M.hooks[name] or {}) do
			fn(...)
		end
	end
	M.free = { [0] = 20 } -- bag -> free slots
	M.family = {} -- bag -> bag family, 0 when not set
	_G.DCIFrame = nil
	_G.C_Container = {
		GetContainerNumFreeSlots = function(bag)
			return M.free[bag] or 0, M.family[bag] or 0
		end,
		GetContainerNumSlots = function(bag)
			local b = M.bags[bag]
			return b and 20 or 0
		end,
		GetContainerItemInfo = function(bag, slot)
			local s = M.bags[bag] and M.bags[bag][slot]
			return s
					and {
						itemID = s[1],
						hyperlink = s.link,
						stackCount = s[2],
						quality = s.quality or 1,
						isBound = s.bound == true,
						hasNoValue = s.noValue == true,
						isLocked = false,
					}
				or nil
		end,
		UseContainerItem = function(bag, slot)
			M.used[#M.used + 1] = { bag, slot }
		end,
	}
	M.used = {} -- { bag, slot } per UseContainerItem call
	M.merchant = false
	M.postBroken = false -- TSM doesn't know the post source
	_G.C_PlayerInteractionManager = {
		IsInteractingWithNpcOfType = function()
			return M.merchant
		end,
	}
	_G.C_SpellBook = {
		IsSpellKnown = function()
			return true
		end,
	}
	M.unknown, M.poisoned, M.timers, M.asked, M.loot = {}, {}, {}, {}, {}
	_G.GetNumLootItems = function()
		return #M.loot
	end
	_G.GetLootSlotLink = function(slot)
		return M.loot[slot] or nil -- false: coins have no link
	end
	_G.C_Timer = {
		NewTicker = noop,
		After = function(_, fn)
			M.timers[#M.timers + 1] = fn
		end,
	}
	_G.CursorHasItem = function()
		return M.cursorItem
	end
	_G.GetSendMailItem = function(i)
		local s = M.sendItems[i]
		if s then
			return "name", s[1], 0, s[2], 1
		end
	end
	_G.ATTACHMENTS_MAX_SEND = 12
	_G.UIParent = widget()
	_G.DEFAULT_CHAT_FRAME = {
		AddMessage = function(_, line)
			M.chat[#M.chat + 1] = line
		end,
	}
	_G.SlashCmdList = {}
	_G.StaticPopupDialogs = {}
	_G.StaticPopup_Show = function(which, text1, _text2, data)
		M.popups[#M.popups + 1] = { which = which, text1 = text1, data = data }
	end
	_G.WOW_PROJECT_ID = 18
	_G.GetBuildInfo = function()
		return "1.60.1", "70790", "Nov 4 2026", 16001
	end
	_G.C_AddOns = {
		GetAddOnMetadata = function()
			return "@project-version@"
		end,
	}
	_G.C_Item = {
		GetItemQualityByID = function()
			return 1
		end,
		GetItemInfoInstant = function(id)
			return id, nil, nil, nil, nil, M.classes[id]
		end,
		IsEquippableItem = function(id)
			return M.equippable[id] == true
		end,
		IsEquippedItem = function(id)
			return M.equipped[id] == true
		end,
	}
	_G.C_EquipmentSet = {
		GetEquipmentSetIDs = function()
			local ids = {}
			for id in pairs(M.sets) do
				ids[#ids + 1] = id
			end
			return ids
		end,
		GetItemIDs = function(id)
			return M.sets[id]
		end,
	}
	_G.ITEM_SOULBOUND = "Soulbound"
	_G.date = function(fmt)
		return os.date(fmt)
	end
	_G.time = function()
		return 1700000000
	end
	_G.issecretvalue = function()
		return false
	end
	_G.GetTime = function()
		return M.clock
	end
	_G.UnitName = function()
		return M.name, M.surname
	end
	_G.Constants = { CharacterNameSeparatorConsts = { CHARACTERNAME_SURNAME_SEPARATOR = " " } }
	_G.GetNormalizedRealmName = function()
		return "TestRealm"
	end
	_G.GetProfessions = function()
		local out = {}
		for i = 1, #M.professions do
			out[i] = i
		end
		return unpack(out)
	end
	_G.GetProfessionInfo = function(i)
		return M.professions[i]
	end
	_G.InCombatLockdown = function()
		return M.combat
	end
	_G.IsAltKeyDown = function()
		return M.alt == true
	end
	_G.IsShiftKeyDown = function()
		return false
	end
	_G.IsControlKeyDown = function()
		return false
	end
	_G.Enum = { TooltipDataType = { Item = 0 }, PlayerInteractionType = { Merchant = 5 } }
	_G.TooltipDataProcessor = {
		AddTooltipPostCall = function(_, fn)
			M.tooltipHook = fn
		end,
	}
	_G.MenuUtil = {
		CreateContextMenu = function(owner, gen)
			M.menus[#M.menus + 1] = { owner = owner, gen = gen }
		end,
	}
	_G.TSM_API = {
		ToItemString = function(link)
			return link:match("^(i:%d+::%d+)") or link:match("^(i:%d+)")
		end,
		IsCustomPriceValid = function()
			return M.postBroken ~= true
		end,
		GetGroupPathByItem = function(s)
			return M.groups[s]
		end,
		GetCustomPriceValue = function(source, s)
			if source == "itemquality" or source == "itemlevel" then
				M.asked[#M.asked + 1] = source .. " " .. s
				return not M.unknown[s] and 2 or nil
			end
			-- like TSM: a disenchant value asked for too early stays empty until a reload
			if source == "dewins" or source == "debound" or source:find("destroy", 1, true) then
				if M.unknown[s] or M.unknown[s:match("^i:%d+")] then
					M.poisoned[s] = true
				end
				if M.poisoned[s] then
					return nil
				end
			end
			if source == "dewins" then
				return M.dewins[s]
			elseif source == "debound" then
				return M.debound[s]
			end
			if source ~= "post" then
				return M.sources[source] and M.sources[source][s]
			end
			return M.prices[s]
		end,
		FormatMoneyString = function(v)
			return v .. "c"
		end,
		GetGroupPaths = function(result)
			local seen = {}
			for _, p in pairs(M.groups) do
				if not seen[p] then
					seen[p] = true
					result[#result + 1] = p
				end
			end
			return result
		end,
		RegisterGroupItemCallback = function(_, fn)
			M.tsmCallback = fn
		end,
	}
	_G.Baganator = {
		Constants = { RefreshReason = { ItemWidgets = 1 } },
		API = {
			RegisterCornerWidget = function(label, id, onUpdate, onInit, pos)
				M.widgets[id] = { label = label, onUpdate = onUpdate, onInit = onInit, pos = pos }
			end,
			IsCornerWidgetActive = function(id)
				return M.widgets[id] ~= nil
			end,
			RequestItemButtonsRefresh = function()
				M.refreshes = M.refreshes + 1
			end,
		},
	}
	_G.BagTriage = nil
	_G.BagTriageDB = nil
	return M
end

-- Loads the addon in TOC order with (ADDON_NAME, namespace) as varargs, then fires ADDON_LOADED and
-- PLAYER_LOGIN the way the client does.
function M.loadAddon(dir, saved)
	local ns = {}
	for _, f in ipairs({ "Groups.lua", "Logic.lua", "Core.lua", "Actions.lua" }) do
		local chunk, err = loadfile(dir .. "/" .. f)
		assert(chunk, err)
		chunk("BagTriage", ns)
	end
	_G.BagTriageDB = saved
	M.fire("ADDON_LOADED", "BagTriage")
	M.fire("PLAYER_LOGIN")
	M.ns = ns
	return ns
end

function M.fire(event, ...)
	for _, f in ipairs(M.frames) do
		if f._OnEvent and (f._events[event] or event == "ADDON_LOADED") then
			f._OnEvent(f, event, ...)
		end
	end
end

-- A menu description that records what was added.
function M.menuDesc()
	local d = { items = {} }
	function d:CreateTitle(text)
		self.items[#self.items + 1] = { title = text }
	end
	function d:CreateButton(text, fn)
		local sub = M.menuDesc()
		sub.text, sub.fn = text, fn
		self.items[#self.items + 1] = sub
		return sub
	end
	return d
end

return M
