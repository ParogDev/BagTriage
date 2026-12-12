-- Addon entry: SavedVariables, the selftest contract, what TSM and the client say about an item, the
-- Baganator corner badges, the Alt+Right-click menu, the tooltip line and /bagtriage.
local ADDON, ns = ...

BagTriage = ns

local L, G = ns.Logic, ns.Groups

ns.VERSION = "0.3.0"
local DB_SCHEMA = 2
-- item classes a disenchant can apply to (Enum.ItemClass Weapon, Armor)
local DE_CLASSES = { [2] = true, [4] = true }
local CACHE_SECONDS = 15
local BADGE_WIDGET, FLAG_WIDGET = "bagtriage", "bagtriage_flag"
local FLAG_COLOR = { 1.00, 0.20, 0.20 }
local NOTE_COLOR = { 1.00, 0.82, 0.00 }

local function isSecret(v)
	return issecretvalue ~= nil and issecretvalue(v)
end

local function print(line)
	DEFAULT_CHAT_FRAME:AddMessage(line)
end

local selftest = {}
ns.selftest = selftest
ns.counters = { flagsCleared = 0, flagsSet = 0, menus = 0, hooked = 0, tsmErrors = 0, notesAdded = 0 }
ns.seen = {} -- itemID -> kind, for the badge count
ns.recent = {} -- the last decisions, for the selftest

local function version()
	local ok, v = pcall(C_AddOns.GetAddOnMetadata, ADDON, "Version")
	if not ok or type(v) ~= "string" or v:find("@", 1, true) then
		return ns.VERSION
	end
	return v
end

local function guard(where, fn, ...)
	local ok, err = pcall(fn, ...)
	if not ok then
		selftest.lastError = { where = where, error = tostring(err), at = date("%Y-%m-%d %H:%M:%S") }
	end
	return ok
end

function ns.initDB(saved)
	local db = type(saved) == "table" and saved or {}
	db.flags = type(db.flags) == "table" and db.flags or {}
	db.characters = type(db.characters) == "table" and db.characters or {}
	-- profession -> crafter's character name; empty until the user sets one (/bagtriage crafter)
	db.crafters = type(db.crafters) == "table" and db.crafters or {}
	-- "i:<itemID>" -> { win, gain, from, at }: what TSM's dewins said the last time the item was badged.
	-- tools/tsm/disenchant.py in the scaffolding reads this shape; keep it exactly.
	db.disenchant = type(db.disenchant) == "table" and db.disenchant or {}
	-- { text, char, at, item = { id, name, group, action } }: notes for a later session with Claude, oldest
	-- first. Only the user adds them (Alt+Right-click > Add a note, /bagtriage note) and clears them.
	db.notes = type(db.notes) == "table" and db.notes or {}
	if (tonumber(db.schema) or 1) < DB_SCHEMA then
		-- schema 1 keyed characters by UnitName's first name only, so every "First Surname" character of the
		-- account shared one entry and one role. Each character re-registers at its next login.
		db.characters = {}
		db.schema = DB_SCHEMA
	end
	db.selftest = db.selftest or {}
	ns.db = db
	BagTriageDB = db
	return db
end

-- ---------------------------------------------------------------------------------------------------------
-- This character: role and professions
-- ---------------------------------------------------------------------------------------------------------
-- "First Surname" on Forever (UnitName returns the two apart), the plain name elsewhere.
function ns.playerName()
	local name, surname = UnitName("player")
	if isSecret(name) or isSecret(surname) then
		return tostring(ns.lastName or "?")
	end
	local consts = Constants and Constants.CharacterNameSeparatorConsts
	local sep = consts and consts.CHARACTERNAME_SURNAME_SEPARATOR or " "
	ns.lastName = L.fullName(name, surname, sep)
	return ns.lastName
end

function ns.charKey()
	local realm = GetNormalizedRealmName and GetNormalizedRealmName()
	return tostring(ns.playerName()) .. "-" .. tostring(realm or "?")
end

function ns.me()
	local key = ns.charKey()
	local c = ns.db.characters[key]
	if type(c) ~= "table" then
		c = { role = "character", professions = {} }
		ns.db.characters[key] = c
	end
	if c.role ~= "bank" then
		c.role = "character"
	end
	return c, key
end

function ns.role()
	return (ns.me()).role
end

function ns.readProfessions()
	local me = ns.me()
	local list, has = {}, {}
	local idx = { GetProfessions() }
	for i = 1, 5 do
		local index = idx[i]
		if index then
			local name = GetProfessionInfo(index)
			if type(name) == "string" and not has[name] then
				has[name] = true
				list[#list + 1] = name
			end
		end
	end
	table.sort(list)
	me.professions = list
	me.seen = time()
	ns.has = has
	return list
end

-- ---------------------------------------------------------------------------------------------------------
-- TSM, through its public API only (TSM_API). Every call is pcall'd: TSM raises on a bad argument.
-- ---------------------------------------------------------------------------------------------------------
function ns.tsmReady()
	return type(TSM_API) == "table"
		and type(TSM_API.GetGroupPathByItem) == "function"
		and type(TSM_API.GetCustomPriceValue) == "function"
end

local function tsmCall(fn, ...)
	local ok, a, b = pcall(fn, ...)
	if not ok then
		ns.counters.tsmErrors = ns.counters.tsmErrors + 1
		ns.tsmError = tostring(a)
		return nil
	end
	return a, b
end

function ns.itemString(itemID, itemLink)
	if type(itemLink) == "string" and not isSecret(itemLink) and TSM_API.ToItemString then
		local s = tsmCall(TSM_API.ToItemString, itemLink)
		if type(s) == "string" then
			return s
		end
	end
	return "i:" .. tostring(itemID)
end

local cache = {}

-- path (or nil) and post value (or nil) for an item, cached for a few seconds: Baganator asks for every
-- button on every refresh.
function ns.lookup(itemID, itemLink)
	local now = GetTime()
	local c = cache[itemID]
	if c and now - c.t < CACHE_SECONDS then
		return c.path, c.post, c.de, c.deClass
	end
	local s = ns.itemString(itemID, itemLink)
	local base = "i:" .. tostring(itemID)
	local path = tsmCall(TSM_API.GetGroupPathByItem, s)
	if path == nil and s ~= base then
		path = tsmCall(TSM_API.GetGroupPathByItem, base)
	end
	local post, err = tsmCall(TSM_API.GetCustomPriceValue, G.postSource, s)
	if type(post) ~= "number" then
		post = nil
		if err then
			ns.postError = tostring(err)
		end
	end
	-- dewins only for weapons and armor: TSM's destroy value also counts milling and prospecting
	local de
	local classID = C_Item.GetItemInfoInstant and select(6, C_Item.GetItemInfoInstant(itemID))
	if DE_CLASSES[classID] then
		de = tsmCall(TSM_API.GetCustomPriceValue, G.deSource, s)
		de = type(de) == "number" and de or nil
	end
	local deClass = DE_CLASSES[classID] == true
	cache[itemID] = { t = now, path = path, post = post, de = de, deClass = deClass }
	return path, post, de, deClass
end

-- The enchanter: the Enchanting crafter when one is set, this character when it has Enchanting, else the
-- first other character known to have it. Returns name or nil, and whether it is this character.
function ns.enchanter()
	local prof = G.enchanting
	local c = L.crafterFor(ns.db.crafters, prof)
	if c then
		return c, L.sameName(ns.playerName(), c)
	end
	if ns.has and ns.has[prof] then
		return ns.playerName(), true
	end
	local _, key = ns.me()
	return L.holder(ns.db.characters, key, prof), false
end

-- Records what dewins said, for tools/tsm/disenchant.py. `from` is the group the item came from: it stays
-- what it was while the item sits in the enchanter group, so the tool can move it back once AH or vendor win;
-- "" when it was already there before BagTriage saw it elsewhere. Keep and Materials are never recorded.
function ns.recordDisenchant(itemID, path, de)
	if not path or L.underAny(path, { G.keep, G.materials }) then
		return
	end
	local key = L.flagKey(itemID)
	local old = ns.db.disenchant[key]
	local from
	if L.underAny(path, { G.toEnchanter }) then
		from = old and old.from or ""
	else
		from = path
	end
	local win = type(de) == "number" and de >= 1
	if old and old.win == win and old.from == from and old.gain == de then
		return
	end
	ns.db.disenchant[key] = { win = win, gain = de, from = from, at = time() }
end

local function holder(prof)
	local _, key = ns.me()
	return L.holder(ns.db.characters, key, prof)
end

local function crafter(prof)
	return L.crafterFor(ns.db.crafters, prof)
end

-- What TSM does with the item on this character. Returns action, path, flag; nil when TSM is absent.
function ns.evaluate(itemID, itemLink, quality)
	if not ns.tsmReady() or type(itemID) ~= "number" then
		return nil
	end
	local path, post, de, deClass = ns.lookup(itemID, itemLink)
	local enchanter, isEnchanter = ns.enchanter()
	local action = L.decide({
		path = path,
		quality = quality,
		role = ns.role(),
		has = ns.has or {},
		postValue = post,
		holder = holder,
		crafter = crafter,
		me = ns.playerName(),
		-- disenchanting needs green or better: a white or grey weapon never badges D
		deGain = (quality == nil or quality >= 2) and de or nil,
		enchanter = enchanter,
		isEnchanter = isEnchanter,
		groups = G,
	})
	if deClass and path and (quality == nil or quality >= 2) then
		ns.recordDisenchant(itemID, path, de)
	end
	local flag, cleared = L.reconcile(ns.db.flags, itemID, path)
	if cleared then
		ns.counters.flagsCleared = ns.counters.flagsCleared + 1
	end
	if ns.seen[itemID] ~= action.kind then
		ns.seen[itemID] = action.kind
		table.insert(ns.recent, 1, { id = itemID, path = path or "", action = L.describe(action) })
		ns.recent[11] = nil
	end
	return action, path, flag
end

function ns.refresh()
	cache = {}
	if Baganator and Baganator.API and Baganator.API.RequestItemButtonsRefresh then
		local reason = Baganator.Constants and Baganator.Constants.RefreshReason
		pcall(Baganator.API.RequestItemButtonsRefresh, reason and { reason.ItemWidgets } or nil)
	end
end

-- ---------------------------------------------------------------------------------------------------------
-- The menu: Alt+Right-click on a Baganator item. Alt+Right is free: right-click alone uses the item, and no
-- default modified click is bound to Alt+Right (Baganator's own Alt-click only highlights similar items).
-- ---------------------------------------------------------------------------------------------------------
local function itemName(bgr)
	if type(bgr.itemLink) == "string" and not isSecret(bgr.itemLink) then
		return bgr.itemLink
	end
	return "item " .. tostring(bgr.itemID)
end

function ns.flag(itemID, want, current, label)
	L.setFlag(ns.db.flags, itemID, want, current, ns.role(), time())
	ns.counters.flagsSet = ns.counters.flagsSet + 1
	print(("BagTriage: flagged %s: TSM should have it in %s"):format(label, want))
	ns.refresh()
end

-- What BagTriage showed for the item when the note was written, so the note reads on its own later.
function ns.itemContext(itemID, itemLink, quality)
	local item = { id = itemID }
	local name = C_Item.GetItemNameByID and C_Item.GetItemNameByID(itemID)
	if type(name) == "string" and not isSecret(name) then
		item.name = name
	elseif type(itemLink) == "string" and not isSecret(itemLink) then
		item.name = itemLink:match("|h%[(.-)%]|h")
	end
	local action, path = ns.evaluate(itemID, itemLink, quality)
	if action then
		item.group = path or ""
		item.action = ("%s (%s)"):format(L.describe(action), action.why)
	end
	return item
end

function ns.addNote(text, item)
	local n = L.addNote(ns.db.notes, text, item, ns.playerName(), time())
	if not n then
		print("BagTriage: empty note, nothing saved")
		return nil
	end
	ns.counters.notesAdded = ns.counters.notesAdded + 1
	local about = item and (" about " .. tostring(item.name or ("item " .. item.id))) or ""
	print(("BagTriage: note %d saved%s. It reaches the file at the next /reload."):format(#ns.db.notes, about))
	return n
end

StaticPopupDialogs.BAGTRIAGE_NOTE = {
	text = "BagTriage note for %s",
	button1 = ACCEPT or "Accept",
	button2 = CANCEL or "Cancel",
	hasEditBox = 1,
	maxLetters = L.NOTE_MAX,
	editBoxWidth = 350,
	OnAccept = function(dialog, item)
		guard("note", ns.addNote, dialog:GetEditBox():GetText(), item)
	end,
	EditBoxOnEnterPressed = function(editBox, item)
		guard("note", ns.addNote, editBox:GetText(), item)
		editBox:GetParent():Hide()
	end,
	EditBoxOnEscapePressed = function(editBox)
		editBox:GetParent():Hide()
	end,
	timeout = 0,
	whileDead = 1,
	hideOnEscape = 1,
}

function ns.openNote(bgr)
	local item = ns.itemContext(bgr.itemID, bgr.itemLink, bgr.quality)
	StaticPopup_Show("BAGTRIAGE_NOTE", tostring(item.name or ("item " .. item.id)), nil, item)
end

local function addTree(desc, node, bgr, current)
	for _, child in ipairs(node.children) do
		local label = child.name .. (child.path == current and " (now)" or "")
		local function pick()
			if child.path == current then
				print("BagTriage: TSM already has it in " .. current)
				return
			end
			ns.flag(bgr.itemID, child.path, current, itemName(bgr))
		end
		if #child.children > 0 then
			local sub = desc:CreateButton(label)
			sub:CreateButton("This group: " .. child.name, pick)
			addTree(sub, child, bgr, current)
		else
			desc:CreateButton(label, pick)
		end
	end
end

function ns.buildMenu(root, bgr)
	local action, path, flag = ns.evaluate(bgr.itemID, bgr.itemLink, bgr.quality)
	root:CreateTitle("BagTriage")
	if not action then
		root:CreateTitle("TSM not loaded: nothing to show")
		return
	end
	root:CreateTitle(("%s (%s)"):format(L.describe(action), action.why))
	root:CreateTitle("Group: " .. (path or "none"))
	if flag then
		root:CreateTitle("Flagged: should be in " .. tostring(flag.want))
	end
	local sub = root:CreateButton("TSM: wrong category...")
	local paths = {}
	tsmCall(TSM_API.GetGroupPaths, paths)
	if #paths == 0 then
		sub:CreateTitle("TSM lists no groups")
	else
		addTree(sub, L.tree(paths), bgr, path)
	end
	if flag then
		root:CreateButton("Clear the flag", function()
			L.clearFlag(ns.db.flags, bgr.itemID)
			ns.refresh()
		end)
	end
	local notes = L.notesFor(ns.db.notes, bgr.itemID)
	if #notes > 0 then
		root:CreateTitle(("Note: %s"):format(notes[#notes].text))
	end
	root:CreateButton("Add a note for Claude...", function()
		guard("openNote", ns.openNote, bgr)
	end)
end

function ns.openMenu(button)
	local bgr = button.BGR
	if type(bgr) ~= "table" or type(bgr.itemID) ~= "number" then
		return
	end
	ns.counters.menus = ns.counters.menus + 1
	MenuUtil.CreateContextMenu(button, function(_, root)
		guard("buildMenu", ns.buildMenu, root, bgr)
	end)
end

local hooked = setmetatable({}, { __mode = "k" })
local hookQueue = {}

local function onItemClick(button, mouseButton)
	if mouseButton == "RightButton" and IsAltKeyDown() and not IsShiftKeyDown() and not IsControlKeyDown() then
		guard("openMenu", ns.openMenu, button)
	end
end

-- A post-hook: the button's own (secure) click runs first and untouched. Hooks wait out combat.
function ns.hook(button)
	if hooked[button] then
		return
	end
	if InCombatLockdown() then
		hookQueue[#hookQueue + 1] = button
		return
	end
	hooked[button] = true
	button:HookScript("OnClick", onItemClick)
	ns.counters.hooked = ns.counters.hooked + 1
end

function ns.flushHooks()
	local q = hookQueue
	hookQueue = {}
	for _, b in ipairs(q) do
		ns.hook(b)
	end
end

-- ---------------------------------------------------------------------------------------------------------
-- Baganator corner widgets: the badge (top left) and the red flag mark (top right)
-- ---------------------------------------------------------------------------------------------------------
local function badgeInit(itemButton)
	local text = itemButton:CreateFontString(nil, "OVERLAY", "NumberFontNormal")
	text.sizeFont = true
	guard("hook", ns.hook, itemButton)
	return text
end

local function badgeUpdate(text, details)
	local action = ns.evaluate(details.itemID, details.itemLink, details.quality)
	if not action then
		return false
	end
	local k = L.KINDS[action.kind]
	text:SetText(k.badge)
	text:SetTextColor(k.color[1], k.color[2], k.color[3])
	return true
end

local function flagInit(itemButton)
	local text = itemButton:CreateFontString(nil, "OVERLAY", "NumberFontNormal")
	text.sizeFont = true
	text:SetText("!")
	text:SetTextColor(FLAG_COLOR[1], FLAG_COLOR[2], FLAG_COLOR[3])
	return text
end

local function flagUpdate(text, details)
	local _, _, flag = ns.evaluate(details.itemID, details.itemLink, details.quality)
	if not flag then
		return false
	end
	text:SetText("!")
	text:SetTextColor(FLAG_COLOR[1], FLAG_COLOR[2], FLAG_COLOR[3])
	return true
end

function ns.registerWidgets()
	if not (Baganator and Baganator.API and Baganator.API.RegisterCornerWidget) then
		ns.baganatorError = "Baganator.API.RegisterCornerWidget absent"
		return false
	end
	local ok1 = guard(
		"registerBadge",
		Baganator.API.RegisterCornerWidget,
		"BagTriage: TSM action",
		BADGE_WIDGET,
		function(t, d)
			local ok, shown = pcall(badgeUpdate, t, d)
			return ok and shown or false
		end,
		badgeInit,
		{ corner = "top_left", priority = 1 }
	)
	local ok2 = guard(
		"registerFlag",
		Baganator.API.RegisterCornerWidget,
		"BagTriage: flagged",
		FLAG_WIDGET,
		function(t, d)
			local ok, shown = pcall(flagUpdate, t, d)
			return ok and shown or false
		end,
		flagInit,
		{ corner = "top_right", priority = 1 }
	)
	ns.widgetsRegistered = ok1 and ok2
	return ns.widgetsRegistered
end

local function widgetActive(id)
	if not (Baganator and Baganator.API and Baganator.API.IsCornerWidgetActive) then
		return false
	end
	local ok, active = pcall(Baganator.API.IsCornerWidgetActive, id)
	return ok and active == true
end

-- ---------------------------------------------------------------------------------------------------------
-- Tooltip line
-- ---------------------------------------------------------------------------------------------------------
local function onTooltip(tooltip, data)
	if type(data) ~= "table" or isSecret(data.id) or type(data.id) ~= "number" or not tooltip.AddLine then
		return
	end
	local quality = C_Item.GetItemQualityByID(data.id)
	if isSecret(quality) then
		quality = nil
	end
	local action, path, flag = ns.evaluate(data.id, nil, quality)
	if not action then
		return
	end
	local k = L.KINDS[action.kind]
	tooltip:AddLine(
		("BagTriage: %s (%s)"):format(L.describe(action), path or "no group"),
		k.color[1],
		k.color[2],
		k.color[3]
	)
	if flag then
		tooltip:AddLine("Flagged: should be in " .. tostring(flag.want), FLAG_COLOR[1], FLAG_COLOR[2], FLAG_COLOR[3])
	end
	local notes = L.notesFor(ns.db.notes, data.id)
	if #notes > 0 then
		local more = #notes > 1 and (" (+%d)"):format(#notes - 1) or ""
		tooltip:AddLine("Note: " .. notes[#notes].text .. more, NOTE_COLOR[1], NOTE_COLOR[2], NOTE_COLOR[3], true)
	end
end

-- ---------------------------------------------------------------------------------------------------------
-- selftest
-- ---------------------------------------------------------------------------------------------------------
function ns.status()
	if not Baganator then
		return "Baganator not loaded: no badges"
	elseif not ns.tsmReady() then
		return "TSM_API absent: badges hidden"
	elseif not ns.widgetsRegistered then
		return "corner widgets not registered: " .. tostring(ns.baganatorError or (selftest.lastError or {}).error)
	elseif not widgetActive(BADGE_WIDGET) then
		return "badge widget in no Baganator corner (Customise > Icons)"
	end
	return "ok"
end

function selftest.snapshot(phase)
	local okB, buildVersion, buildNumber, _, interface = pcall(GetBuildInfo)
	local me = ns.me()
	local byKind = {}
	for _, kind in pairs(ns.seen) do
		byKind[kind] = (byKind[kind] or 0) + 1
	end
	local groups
	if ns.tsmReady() and TSM_API.GetGroupPaths then
		local paths = {}
		tsmCall(TSM_API.GetGroupPaths, paths)
		groups = #paths
	end
	ns.db.selftest = {
		phase = phase,
		version = version(),
		build = okB and (tostring(buildVersion) .. "." .. tostring(buildNumber)) or "GetBuildInfo failed",
		interface = okB and interface or nil,
		project = WOW_PROJECT_ID,
		loadedAt = selftest.loadedAt,
		savedAt = date("%Y-%m-%d %H:%M:%S"),
		status = ns.status(),
		tsm = { found = ns.tsmReady(), groups = groups, lastError = ns.tsmError, postError = ns.postError },
		baganator = {
			found = Baganator ~= nil,
			registered = ns.widgetsRegistered == true,
			badgeActive = widgetActive(BADGE_WIDGET),
			flagActive = widgetActive(FLAG_WIDGET),
			error = ns.baganatorError,
		},
		role = me.role,
		professions = me.professions,
		badges = L.count(ns.seen),
		byKind = byKind,
		flags = L.count(ns.db.flags),
		notes = #ns.db.notes,
		crafters = L.count(ns.db.crafters),
		disenchant = (function()
			local wins = 0
			for _, d in pairs(ns.db.disenchant) do
				if d.win then
					wins = wins + 1
				end
			end
			local enchanter, isEnchanter = ns.enchanter()
			return {
				recorded = L.count(ns.db.disenchant),
				wins = wins,
				enchanterKnown = enchanter ~= nil,
				isEnchanter = isEnchanter == true,
			}
		end)(),
		fullName = (function()
			local surname = select(2, UnitName("player"))
			return not isSecret(surname) and type(surname) == "string" and surname ~= ""
		end)(),
		counters = ns.counters,
		recent = ns.recent,
		lastError = selftest.lastError,
	}
	return ns.db.selftest
end

-- ---------------------------------------------------------------------------------------------------------
-- /bagtriage
-- ---------------------------------------------------------------------------------------------------------
function ns.statusLines()
	local me = ns.me()
	local out = {
		("BagTriage %s: role %s, professions: %s"):format(
			version(),
			me.role,
			#me.professions > 0 and table.concat(me.professions, ", ") or "none"
		),
		("  %d items badged, %d flags. Status: %s"):format(L.count(ns.seen), L.count(ns.db.flags), ns.status()),
		("  Enchanter: %s."):format(tostring((ns.enchanter()) or "none known")),
		("  %d notes for Claude."):format(#ns.db.notes),
		"  /bagtriage bank | character | flags | crafter <profession> <name|none>.",
		"  /bagtriage note <text> | notes | notes clear.",
		"  Alt+Right-click an item in the bags to flag a wrong TSM group or add a note.",
	}
	return out
end

SLASH_BAGTRIAGE1 = "/bagtriage"
SlashCmdList.BAGTRIAGE = function(msg)
	msg = type(msg) == "string" and msg or ""
	local cmd = (msg:match("^(%S*)") or ""):lower()
	if cmd == "crafter" then
		-- /bagtriage crafter <profession> <name|none>; the profession may be two words (First Aid)
		-- and the name may hold a space (Forever's "First Surname")
		local rest = msg:match("^%S+%s+(.-)%s*$") or ""
		local prof, name = L.parseCrafter(G, rest)
		if not prof or not name then
			print("BagTriage: /bagtriage crafter <profession> <name>, or <profession> none to clear")
			return
		end
		if name:lower() == "none" then
			ns.db.crafters[prof] = nil
			print(("BagTriage: no %s crafter: back to the role table"):format(prof))
		else
			ns.db.crafters[prof] = name
			print(("BagTriage: %s is the %s crafter"):format(name, prof))
		end
		ns.refresh()
	elseif cmd == "bank" or cmd == "character" then
		ns.me().role = cmd
		ns.refresh()
		print(("BagTriage: this character is now a %s"):format(cmd == "bank" and "Bank (the poster)" or "Character"))
	elseif cmd == "note" then
		-- /bagtriage note <text>; Shift-click an item into the line to tie the note to it
		local text = msg:match("^%S+%s+(.-)%s*$") or ""
		local id = L.noteItemID(text)
		if text == "" then
			print("BagTriage: /bagtriage note <text>. Shift-click an item into the line to tie the note to it.")
			return
		end
		local item
		if id then
			local quality = C_Item.GetItemQualityByID(id)
			item = ns.itemContext(id, text:match("|c.-|r"), not isSecret(quality) and quality or nil)
		end
		ns.addNote(text, item)
	elseif cmd == "notes" then
		local sub = (msg:match("^%S+%s+(%S+)") or ""):lower()
		if sub == "clear" then
			local n = #ns.db.notes
			ns.db.notes = {}
			print(("BagTriage: %d notes cleared"):format(n))
			return
		end
		print(("BagTriage: %d notes"):format(#ns.db.notes))
		for i, n in ipairs(ns.db.notes) do
			local tag = n.item and ("[" .. tostring(n.item.name or n.item.id) .. "]")
			local about = tag and not n.text:find(tag, 1, true) and (tag .. " ") or ""
			print(("  %d. %s%s"):format(i, about, n.text))
		end
	elseif cmd == "flags" then
		local keys = {}
		for key in pairs(ns.db.flags) do
			keys[#keys + 1] = key
		end
		table.sort(keys)
		print(("BagTriage: %d flags"):format(#keys))
		for _, key in ipairs(keys) do
			local f = ns.db.flags[key]
			print(
				("  %s: %s -> %s (%s)"):format(
					key,
					f.from ~= "" and f.from or "no group",
					tostring(f.want),
					tostring(f.role)
				)
			)
		end
	else
		for _, line in ipairs(ns.statusLines()) do
			print(line)
		end
	end
end

-- ---------------------------------------------------------------------------------------------------------
-- Wiring
-- ---------------------------------------------------------------------------------------------------------
-- Baganator is an OptionalDep, so it is loaded by now; its corner auto-insert waits for its own load.
guard("registerWidgets", ns.registerWidgets)

local frame = CreateFrame("Frame")
ns.frame = frame
frame:RegisterEvent("ADDON_LOADED")
frame:RegisterEvent("PLAYER_LOGIN")
frame:RegisterEvent("PLAYER_LOGOUT")
frame:RegisterEvent("SKILL_LINES_CHANGED")
frame:RegisterEvent("PLAYER_REGEN_ENABLED")
frame:SetScript("OnEvent", function(_, event, ...)
	if event == "ADDON_LOADED" then
		if ... == ADDON then
			ns.initDB(BagTriageDB)
		end
	elseif event == "PLAYER_LOGIN" then
		selftest.loadedAt = date("%Y-%m-%d %H:%M:%S")
		guard("professions", ns.readProfessions)
		if ns.tsmReady() and TSM_API.RegisterGroupItemCallback then
			guard("tsmCallback", TSM_API.RegisterGroupItemCallback, "BagTriage:Badges", ns.refresh)
		end
		if TooltipDataProcessor and Enum.TooltipDataType then
			TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, function(tooltip, data)
				guard("tooltip", onTooltip, tooltip, data)
			end)
		end
		guard("snapshot", selftest.snapshot, "login")
	elseif event == "PLAYER_LOGOUT" then
		guard("snapshot", selftest.snapshot, "logout")
	elseif not ns.db then
		return
	elseif event == "SKILL_LINES_CHANGED" then
		guard("professions", ns.readProfessions)
		ns.refresh()
	elseif event == "PLAYER_REGEN_ENABLED" then
		guard("hooks", ns.flushHooks)
	end
end)
