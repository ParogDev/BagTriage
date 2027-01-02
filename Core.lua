-- Addon entry: SavedVariables, the selftest contract, what TSM and the client say about an item, the
-- Baganator corner badges, the Alt+Right-click menu, the tooltip line and /bagtriage.
local ADDON, ns = ...

BagTriage = ns

local L, G = ns.Logic, ns.Groups

ns.VERSION = "0.7.1"
local DB_SCHEMA = 2
-- item classes a disenchant can apply to (Enum.ItemClass Weapon, Armor)
local DE_CLASSES = { [2] = true, [4] = true }
local CACHE_SECONDS = 15
local BADGE_WIDGET, FLAG_WIDGET, HABIT_WIDGET = "bagtriage", "bagtriage_flag", "bagtriage_habit"
local FLAG_COLOR = { 1.00, 0.20, 0.20 }
local NOTE_COLOR = { 1.00, 0.82, 0.00 }
local HABIT_COLOR = { 1.00, 0.85, 0.10 }
local HABIT_TEXT_COLOR = { 0.80, 0.80, 0.65 }
-- the Disenchant spell
local DISENCHANT_SPELL = 13262

local function isSecret(v)
	return issecretvalue ~= nil and issecretvalue(v)
end

local function print(line)
	DEFAULT_CHAT_FRAME:AddMessage(line)
end

local selftest = {}
ns.selftest = selftest
ns.counters = {
	flagsCleared = 0,
	flagsSet = 0,
	menus = 0,
	hooked = 0,
	tsmErrors = 0,
	notesAdded = 0,
	habitEvents = 0,
	habitScans = 0,
	habitSecretSkips = 0,
	mailsSent = 0,
	mailsFailed = 0,
}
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
	-- "<Full Name>-<realm>" -> "i:<itemID>" -> { n, q, at, to }: what the player did with the item (L.record).
	-- tools/tsm/habits.py in the scaffolding reads this shape; keep it exactly.
	db.habits = type(db.habits) == "table" and db.habits or {}
	-- open DeleteCheapestItem's list at this many free slots; nil is off (/bagtriage slots)
	db.lowSlots = type(db.lowSlots) == "number" and db.lowSlots or nil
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

-- Whether TSM knows the source behind Post and Sell. GetCustomPriceValue can't tell: it returns an error for an
-- item that merely has no value, too.
function ns.postSourceValid()
	return tsmCall(TSM_API.IsCustomPriceValid, G.postSource) == true
end

-- Whether TSM knows the item well enough to be asked for `destroy`, or for a source built on it. TSM keeps the
-- first answer until a /reload, and right after a loot that answer is "no value": its Destroying window then
-- lists the item whatever it is worth, and dewins never wins. Quality belongs to the copy, item level to the
-- base item; unlike `destroy`, TSM asks for both again once the item's data arrives.
local function destroyReady(s, base)
	return type(tsmCall(TSM_API.GetCustomPriceValue, "itemquality", s)) == "number"
		and type(tsmCall(TSM_API.GetCustomPriceValue, "itemlevel", base)) == "number"
end

-- TSM's Destroying window asks for `destroy` itself, as soon as it knows the copy's quality. Asking about every
-- weapon and armor in the loot window makes TSM fetch the copy and its base item before they reach the bags.
function ns.warmLoot()
	if not ns.tsmReady() then
		return
	end
	for slot = 1, GetNumLootItems() do
		local link = GetLootSlotLink(slot)
		if type(link) == "string" and not isSecret(link) then
			local itemID, _, _, _, _, classID = C_Item.GetItemInfoInstant(link)
			if itemID and DE_CLASSES[classID] then
				local base = "i:" .. itemID
				tsmCall(TSM_API.GetCustomPriceValue, "itemlevel", base)
				destroyReady(ns.itemString(itemID, link), base)
			end
		end
	end
end

-- Item data that is late gets another look, a few times per item: nothing else redraws the badge by then.
local RETRY_SECONDS, MAX_RETRIES = 0.5, 10
local retries, retryPending = {}, false
local function retryLater(s)
	local n = (retries[s] or 0) + 1
	if retryPending or n > MAX_RETRIES then
		return
	end
	retries[s] = n
	retryPending = true
	C_Timer.After(RETRY_SECONDS, function()
		retryPending = false
		ns.refresh()
	end)
end

-- path (or nil) and post value (or nil) for an item, cached for a few seconds: Baganator asks for every
-- button on every refresh. Keyed by item string: two greens with one ID and different suffixes differ in price.
function ns.lookup(itemID, itemLink)
	local now = GetTime()
	local s = ns.itemString(itemID, itemLink)
	local c = cache[s]
	if c and now - c.t < CACHE_SECONDS then
		return c.path, c.post, c.de, c.deClass, c.deBound, c.classID, c.vendor
	end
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
	local de, deBound
	local classID = C_Item.GetItemInfoInstant and select(6, C_Item.GetItemInfoInstant(itemID))
	if DE_CLASSES[classID] then
		if destroyReady(s, base) then
			de = tsmCall(TSM_API.GetCustomPriceValue, G.deSource, s)
			de = type(de) == "number" and de or nil
			deBound = tsmCall(TSM_API.GetCustomPriceValue, G.deBoundSource, s)
			deBound = type(deBound) == "number" and deBound or nil
		else
			retryLater(s)
		end
	end
	local deClass = DE_CLASSES[classID] == true
	local vendor = tsmCall(TSM_API.GetCustomPriceValue, G.vendorSource, s)
	vendor = type(vendor) == "number" and vendor >= 1
	cache[s] = {
		t = now,
		path = path,
		post = post,
		de = de,
		deClass = deClass,
		deBound = deBound,
		classID = classID,
		vendor = vendor,
	}
	return path, post, de, deClass, deBound, classID, vendor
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

local function crafter(prof)
	return L.crafterFor(ns.db.crafters, prof)
end

-- itemID -> true for everything in one of this character's equipment sets. Built on first use, and again after
-- EQUIPMENT_SETS_CHANGED; not remembered while the client reports no sets, as early in a login. A set the client
-- won't list makes all gear count as in a set: better to sell nothing than a piece of it.
local setItems
local function inEquipmentSet(itemID, isGear)
	if not setItems then
		local ids = C_EquipmentSet.GetEquipmentSetIDs()
		if #ids == 0 then
			return false
		end
		local items = {}
		for _, setID in ipairs(ids) do
			local list = C_EquipmentSet.GetItemIDs(setID)
			if not list then
				return isGear
			end
			for _, id in pairs(list) do
				items[id] = true
			end
		end
		setItems = items
	end
	return setItems[itemID] == true
end

-- The sell and disenchant buttons read the sets afresh before they act.
function ns.forgetSets()
	setItems = nil
end

function ns.onSetsChanged()
	setItems = nil
	ns.refresh()
end

-- What TSM does with the item on this character. `bound`: this copy is soulbound.
-- Returns action, path, flag; nil when TSM is absent.
function ns.evaluate(itemID, itemLink, quality, bound)
	if not ns.tsmReady() or type(itemID) ~= "number" then
		return nil
	end
	local path, post, de, deClass, deBound, classID, vendor = ns.lookup(itemID, itemLink)
	local gain = de
	if bound then
		gain = deBound
	end
	local worn = deClass and C_Item.IsEquippedItem(itemID)
	-- disenchanting needs green or better: a white or grey weapon never badges D. Nor does worn gear.
	if (quality ~= nil and quality < 2) or worn then
		gain = nil
	end
	local enchanter, isEnchanter = ns.enchanter()
	local action = L.decide({
		path = path,
		class = classID,
		vendor = vendor,
		quality = quality,
		role = ns.role(),
		has = ns.has or {},
		postValue = post,
		crafter = crafter,
		me = ns.playerName(),
		deGain = gain,
		bound = bound,
		inUse = (worn and bound) or inEquipmentSet(itemID, deClass),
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
	if ns.actions then
		ns.actions.dirty = true
	end
	if Baganator and Baganator.API and Baganator.API.RequestItemButtonsRefresh then
		local reason = Baganator.Constants and Baganator.Constants.RefreshReason
		pcall(Baganator.API.RequestItemButtonsRefresh, reason and { reason.ItemWidgets } or nil)
	end
end

-- ---------------------------------------------------------------------------------------------------------
-- Habits: the bags are counted after every change, and a loss is named by what is open or what just
-- happened (L.attribute). Mail is recorded from the SendMail hook at MAIL_SEND_SUCCESS, with the recipient.
-- ---------------------------------------------------------------------------------------------------------
ns.open = {} -- window -> true while it is open: bank, merchant, auction, mail, trade, craft
ns.marks = {} -- action -> GetTime() of the last delete, equip, quest turn-in, disenchant, player cast
ns.closed = {} -- window -> GetTime() it closed (L.attribute keeps it open a little longer)

function ns.setOpen(window, isOpen)
	if isOpen then
		ns.open[window] = true
		ns.closed[window] = nil
	elseif ns.open[window] then
		ns.open[window] = nil
		ns.closed[window] = GetTime()
	end
end
ns.pendingMail = {} -- { to, items = { { id, q } } } per SendMail call, oldest first
ns.lastHabit = nil -- the last recorded action, for the selftest

-- bags 0..4 plus the reagent bag when the client has one; never the bank
local function lastBag()
	local c = Constants and Constants.InventoryConstants
	if c and type(c.NumBagSlots) == "number" then
		return c.NumBagSlots + (tonumber(c.NumReagentBagSlots) or 0)
	end
	return 4
end

-- itemID -> count in the carried bags, or nil when the client hands over a secret (the scan is then skipped
-- and the old counts stay the baseline).
function ns.bagCounts()
	local counts = {}
	for bag = 0, lastBag() do
		local slots = C_Container.GetContainerNumSlots(bag)
		if isSecret(slots) then
			return nil
		end
		for slot = 1, tonumber(slots) or 0 do
			local info = C_Container.GetContainerItemInfo(bag, slot)
			if info then
				local id, n = info.itemID, info.stackCount
				if isSecret(id) or isSecret(n) then
					return nil
				end
				if type(id) == "number" then
					counts[id] = (counts[id] or 0) + (tonumber(n) or 1)
				end
			end
		end
	end
	return counts
end

function ns.habitsFor(key)
	local h = ns.db.habits[key]
	if type(h) ~= "table" then
		h = {}
		ns.db.habits[key] = h
	end
	return h
end

-- Records one occasion; redraws the bags when the item's habit changed.
function ns.recordHabit(itemID, action, qty, to)
	local _, key = ns.me()
	local habits = ns.habitsFor(key)
	local ikey = L.flagKey(itemID)
	local before = L.habit(habits[ikey])
	local rec = L.record(habits, ikey, action, qty, time(), to)
	local after = L.habit(rec)
	ns.counters.habitEvents = ns.counters.habitEvents + 1
	ns.lastHabit = { id = itemID, action = action, qty = qty, at = date("%Y-%m-%d %H:%M:%S") }
	if (before and before.kind) ~= (after and after.kind) or (before and before.to) ~= (after and after.to) then
		ns.refresh()
	end
end

function ns.scanBags()
	-- a split stack on the cursor already left its slot: wait until it lands (CURSOR_CHANGED rescans)
	if CursorHasItem and CursorHasItem() then
		return
	end
	local counts = ns.bagCounts()
	ns.counters.habitScans = ns.counters.habitScans + 1
	if not counts then
		-- what happens behind the secret is unknown: the next readable scan starts a new baseline rather than
		-- pinning everything lost meanwhile on whatever window is open then
		ns.counters.habitSecretSkips = ns.counters.habitSecretSkips + 1
		ns.bagBase = nil
		return
	end
	local old = ns.bagBase
	ns.bagBase = counts
	if not old then
		return
	end
	local losses = L.losses(old, counts)
	if next(losses) == nil then
		return
	end
	local action, mark = L.attribute({ open = ns.open, closed = ns.closed, marks = ns.marks }, GetTime())
	if mark then
		ns.marks[mark] = nil
	end
	if not action then
		return
	end
	for id, lost in pairs(losses) do
		-- gear that leaves the bags with nothing open was put on (PLAYER_EQUIPMENT_CHANGED may come after)
		local a = action
		if a == "use" and C_Item.IsEquippableItem and C_Item.IsEquippableItem(id) then
			a = "equip"
		end
		ns.recordHabit(id, a, lost)
	end
end

-- hooksecurefunc("SendMail"): runs after the call, while the attachments are still on the send form.
function ns.onSendMail(to)
	local items = {}
	for i = 1, ATTACHMENTS_MAX_SEND or 12 do
		local _, id, _, count = GetSendMailItem(i)
		if type(id) == "number" and not isSecret(id) then
			items[#items + 1] = { id = id, q = tonumber(count) or 1 }
		end
	end
	-- queued even when empty: MAIL_SEND_SUCCESS and MAIL_FAILED answer every send in order
	ns.pendingMail[#ns.pendingMail + 1] =
		{ to = not isSecret(to) and tostring(to or "") or "", items = items, at = GetTime() }
end

-- A send answered later than this is not answered: its entry is dropped, so a stray MAIL_FAILED or a lost
-- answer cannot pair later sends with the wrong items. The queue outlives MAIL_CLOSED.
local MAIL_ANSWER_SECONDS = 30

function ns.onMailResult(ok)
	local now = GetTime()
	while ns.pendingMail[1] and now - ns.pendingMail[1].at > MAIL_ANSWER_SECONDS do
		table.remove(ns.pendingMail, 1)
	end
	local m = table.remove(ns.pendingMail, 1)
	if not m then
		return
	end
	if not ok then
		ns.counters.mailsFailed = ns.counters.mailsFailed + 1
		return
	end
	ns.counters.mailsSent = ns.counters.mailsSent + 1
	for _, it in ipairs(m.items) do
		ns.recordHabit(it.id, "mail", it.q, m.to)
	end
end

local OPEN_EVENTS = {
	BANKFRAME_OPENED = { "bank", true },
	BANKFRAME_CLOSED = { "bank", false },
	MERCHANT_SHOW = { "merchant", true },
	MERCHANT_CLOSED = { "merchant", false },
	AUCTION_HOUSE_SHOW = { "auction", true },
	AUCTION_HOUSE_CLOSED = { "auction", false },
	MAIL_SHOW = { "mail", true },
	MAIL_CLOSED = { "mail", false },
	TRADE_SHOW = { "trade", true },
	TRADE_CLOSED = { "trade", false },
	TRADE_SKILL_SHOW = { "craft", true },
	TRADE_SKILL_CLOSE = { "craft", false },
}
ns.OPEN_EVENTS = OPEN_EVENTS

-- Enum.PlayerInteractionType -> window, for clients that announce the windows through the interaction manager
local function interactionWindow(kind)
	local t = Enum and Enum.PlayerInteractionType
	if not t or type(kind) ~= "number" then
		return nil
	end
	local map = {
		[t.Banker or -1] = "bank",
		[t.Merchant or -1] = "merchant",
		[t.Auctioneer or -1] = "auction",
		[t.MailInfo or -1] = "mail",
		[t.TradePartner or -1] = "trade",
	}
	return map[kind]
end

-- The pending mail queue and the open windows end with the session, so a /reload starts clean.
function ns.onHabitEvent(event, ...)
	local o = OPEN_EVENTS[event]
	if o then
		ns.setOpen(o[1], o[2])
		return
	end
	if event == "PLAYER_INTERACTION_MANAGER_FRAME_SHOW" or event == "PLAYER_INTERACTION_MANAGER_FRAME_HIDE" then
		local w = interactionWindow(...)
		if w then
			ns.setOpen(w, event == "PLAYER_INTERACTION_MANAGER_FRAME_SHOW")
		end
	elseif event == "BAG_UPDATE_DELAYED" then
		ns.scanBags()
	elseif event == "CURSOR_CHANGED" then
		if not (CursorHasItem and CursorHasItem()) then
			ns.scanBags()
		end
	elseif event == "PLAYER_EQUIPMENT_CHANGED" then
		-- the login burst fires before any baseline: no loss can follow from it
		if ns.bagBase then
			ns.marks.equip = GetTime()
		end
	elseif event == "QUEST_TURNED_IN" then
		ns.marks.quest = GetTime()
	elseif event == "UNIT_SPELLCAST_SUCCEEDED" then
		local unit, _, spellID = ...
		if unit == "player" then
			if not isSecret(spellID) and spellID == DISENCHANT_SPELL then
				ns.marks.disenchant = GetTime()
			else
				-- drinking, eating, bandaging, applying a poison: a use is a cast
				ns.marks.cast = GetTime()
			end
		end
	elseif event == "MAIL_SEND_SUCCESS" then
		ns.onMailResult(true)
	elseif event == "MAIL_FAILED" then
		ns.onMailResult(false)
	end
end

ns.HABIT_EVENTS = {
	"BAG_UPDATE_DELAYED",
	"CURSOR_CHANGED",
	"PLAYER_EQUIPMENT_CHANGED",
	"QUEST_TURNED_IN",
	"MAIL_SEND_SUCCESS",
	"MAIL_FAILED",
	"PLAYER_INTERACTION_MANAGER_FRAME_SHOW",
	"PLAYER_INTERACTION_MANAGER_FRAME_HIDE",
}
for event in pairs(OPEN_EVENTS) do
	ns.HABIT_EVENTS[#ns.HABIT_EVENTS + 1] = event
end

-- ---------------------------------------------------------------------------------------------------------
-- Low on space: DeleteCheapestItem's list opens at db.lowSlots free slots and stays until the user closes it.
-- Opened through its /dci command, outside its own looting triggers, so the end of looting doesn't close it
-- (as long as its "Looting items" option is off). BagTriage never deletes anything itself.
-- ---------------------------------------------------------------------------------------------------------
ns.slots = {} -- { free, level, opened, state }: the last look, for the selftest

-- Free slots in the bags that take any item (family 0, not the reagent bag); nil when the client hides them.
function ns.freeSlots()
	local c = Constants and Constants.InventoryConstants
	local free = 0
	for bag = 0, c and tonumber(c.NumBagSlots) or 4 do
		local n, family = C_Container.GetContainerNumFreeSlots(bag)
		if isSecret(n) or isSecret(family) then
			return nil
		end
		if family == 0 then
			free = free + (tonumber(n) or 0)
		end
	end
	return free
end

function ns.checkSlots()
	local s = ns.slots
	if not ns.db.lowSlots then
		s.state = "off"
		return
	end
	local free = ns.freeSlots()
	s.free = free
	if not free then
		s.state = "free slots are secret right now"
		return
	end
	local level, open = L.lowSlots(s.level, free, ns.db.lowSlots)
	if not open then
		-- full back to nearly full keeps the higher level: only real room arms the list again
		if level == 0 then
			s.level = 0
		end
		s.state = "ok"
		return
	end
	local toggle = SlashCmdList.DCI
	if not (toggle and DCIFrame) then
		s.state = "DeleteCheapestItem not loaded"
		return
	end
	if not DCIFrame:IsShown() then
		toggle("")
		if not DCIFrame:IsShown() then
			-- its "Allow window in combat" may be off: the next bag change tries again
			s.state = "DeleteCheapestItem did not open its window"
			return
		end
		s.opened = (s.opened or 0) + 1
	end
	s.level = level
	s.state = "ok"
end

-- This character's record for an item, its habit, and whether the habit disagrees with TSM's action.
function ns.habitOf(itemID, action)
	local _, key = ns.me()
	local rec = (ns.db.habits[key] or {})[L.flagKey(itemID)]
	local h = L.habit(rec)
	local differs = L.habitDiffers(h, action, {
		role = ns.role(),
		isBank = function(name)
			return L.isBankName(ns.db.characters, name)
		end,
	})
	return rec, h, differs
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
	local action, path, flag = ns.evaluate(bgr.itemID, bgr.itemLink, bgr.quality, bgr.isBound)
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
	local action = ns.evaluate(details.itemID, details.itemLink, details.quality, details.isBound)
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
	local _, _, flag = ns.evaluate(details.itemID, details.itemLink, details.quality, details.isBound)
	if not flag then
		return false
	end
	text:SetText("!")
	text:SetTextColor(FLAG_COLOR[1], FLAG_COLOR[2], FLAG_COLOR[3])
	return true
end

-- The yellow dot: what you keep doing with the item is not what TSM does with it.
local function habitInit(itemButton)
	local dot = itemButton:CreateTexture(nil, "OVERLAY")
	dot:SetColorTexture(HABIT_COLOR[1], HABIT_COLOR[2], HABIT_COLOR[3], 1)
	dot:SetSize(6, 6)
	return dot
end

local function habitUpdate(_, details)
	local action = ns.evaluate(details.itemID, details.itemLink, details.quality, details.isBound)
	if not action then
		return false
	end
	local _, _, differs = ns.habitOf(details.itemID, action)
	return differs == true
end

function ns.registerWidgets()
	if not (Baganator and Baganator.API and Baganator.API.RegisterCornerWidget) then
		ns.baganatorError = "Baganator.API.RegisterCornerWidget absent"
		return false
	end
	local ok3 = guard(
		"registerHabit",
		Baganator.API.RegisterCornerWidget,
		"BagTriage: habit differs from TSM",
		HABIT_WIDGET,
		function(t, d)
			local ok, shown = pcall(habitUpdate, t, d)
			return ok and shown or false
		end,
		habitInit,
		{ corner = "bottom_left", priority = 1 }
	)
	ns.habitWidgetRegistered = ok3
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
-- Whether the item in a tooltip is this character's bound copy: the client prints ITEM_SOULBOUND near the top.
local function tooltipBound(data)
	local soulbound = _G.ITEM_SOULBOUND
	for i = 1, math.min(8, type(data.lines) == "table" and #data.lines or 0) do
		local text = data.lines[i].leftText
		if not isSecret(text) and text ~= nil and text == soulbound then
			return true
		end
	end
	return false
end

-- What this copy is worth each way, for the tooltip: the auction only when it isn't soulbound,
-- disenchanting only on the enchanter. Auction and disenchant are after the 5% cut. nil for no price.
function ns.worthText(itemID, bound, itemLink)
	if not ns.tsmReady() or type(TSM_API.FormatMoneyString) ~= "function" then
		return nil
	end
	local s = ns.itemString(itemID, itemLink)
	local function value(source)
		local v = tsmCall(TSM_API.GetCustomPriceValue, source, s)
		return type(v) == "number" and v >= 1 and tsmCall(TSM_API.FormatMoneyString, math.floor(v)) or nil
	end
	local classID = C_Item.GetItemInfoInstant and select(6, C_Item.GetItemInfoInstant(itemID))
	local _, isEnchanter = ns.enchanter()
	local canAsk = isEnchanter and DE_CLASSES[classID] and destroyReady(s, "i:" .. tostring(itemID))
	return L.worthText({
		disenchant = canAsk and value(G.dustSource) or nil,
		vendor = value(G.vendorSource),
		auction = not bound and value(G.auctionSource) or nil,
		bound = bound,
	})
end

local function onTooltip(tooltip, data)
	if type(data) ~= "table" or isSecret(data.id) or type(data.id) ~= "number" or not tooltip.AddLine then
		return
	end
	local quality = C_Item.GetItemQualityByID(data.id)
	if isSecret(quality) then
		quality = nil
	end
	local bound = tooltipBound(data)
	local action, path, flag = ns.evaluate(data.id, data.hyperlink, quality, bound)
	if not action then
		return
	end
	local k = L.KINDS[action.kind]
	-- the group explains the verdict only when it decided it: otherwise say the reason
	local because = (action.inUse or not path) and action.why or path
	tooltip:AddLine(("BagTriage: %s (%s)"):format(L.describe(action), because), k.color[1], k.color[2], k.color[3])
	local worth = action.kind ~= "keep" and ns.worthText(data.id, bound, data.hyperlink)
	if worth then
		tooltip:AddLine(worth, 1, 1, 1)
	end
	if flag then
		tooltip:AddLine("Flagged: should be in " .. tostring(flag.want), FLAG_COLOR[1], FLAG_COLOR[2], FLAG_COLOR[3])
	end
	local rec, h, differs = ns.habitOf(data.id, action)
	-- the counts only when they disagree with the verdict: otherwise they are noise
	local said = differs and L.habitText(rec)
	if said then
		tooltip:AddLine(said, HABIT_TEXT_COLOR[1], HABIT_TEXT_COLOR[2], HABIT_TEXT_COLOR[3], true)
	end
	if differs then
		local mine = L.KINDS[h.kind].words .. (h.to and (" -> " .. h.to) or "")
		tooltip:AddLine(
			("Your habit: %s. TSM says %s."):format(mine, L.describe(action)),
			HABIT_COLOR[1],
			HABIT_COLOR[2],
			HABIT_COLOR[3],
			true
		)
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
		habits = (function()
			local _, key = ns.me()
			local items, habits = 0, 0
			for _, rec in pairs(ns.db.habits[key] or {}) do
				items = items + 1
				if L.habit(rec) then
					habits = habits + 1
				end
			end
			return {
				items = items,
				habits = habits,
				characters = L.count(ns.db.habits),
				widget = ns.habitWidgetRegistered == true,
				widgetActive = widgetActive(HABIT_WIDGET),
				baseline = ns.bagBase ~= nil,
				open = ns.open,
				pendingMail = #ns.pendingMail,
				last = ns.lastHabit,
			}
		end)(),
		slots = {
			threshold = ns.db.lowSlots,
			free = ns.slots.free,
			opened = ns.slots.opened or 0,
			state = ns.slots.state,
			deleteCheapestItem = SlashCmdList.DCI ~= nil,
		},
		actions = ns.actions and ns.actions.status(),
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
		"  /bagtriage note <text> | notes | notes clear | habits | slots <number|off>.",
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
	elseif cmd == "slots" then
		-- /bagtriage slots <number|off>: when DeleteCheapestItem's list opens by itself, on every character
		local arg = msg:match("^%S+%s+(.-)%s*$") or ""
		local n = L.parseSlots(arg)
		if n == nil then
			if arg ~= "" then
				print("BagTriage: /bagtriage slots <0 to 50>, or off")
			end
			local at = ns.db.lowSlots
			print(
				at and ("BagTriage: the delete list opens at %d free slots"):format(at)
					or "BagTriage: the delete list does not open by itself (/bagtriage slots 5)"
			)
			return
		end
		ns.db.lowSlots = n or nil
		ns.slots.level = nil
		if not n then
			print("BagTriage: the delete list no longer opens by itself")
		elseif not SlashCmdList.DCI then
			print("BagTriage: this needs the addon DeleteCheapestItem, which is not loaded")
		else
			print(("BagTriage: the delete list opens at %d free slots and stays until you close it."):format(n))
			print('  In /dci settings, untick "Looting items", or it closes when looting ends.')
		end
		ns.checkSlots()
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
	elseif cmd == "habits" then
		-- the items where what you do disagrees with TSM, on this character
		local _, key = ns.me()
		local lines = {}
		for ikey, rec in pairs(ns.db.habits[key] or {}) do
			local id = tonumber(ikey:match("^i:(%d+)"))
			local action = id and ns.evaluate(id, nil, C_Item.GetItemQualityByID(id))
			local _, h, differs = ns.habitOf(id, action)
			if differs then
				local name = C_Item.GetItemNameByID and C_Item.GetItemNameByID(id)
				lines[#lines + 1] = ("  %s: %s, TSM says %s (%s)"):format(
					type(name) == "string" and not isSecret(name) and name or ikey,
					L.KINDS[h.kind].words .. (h.to and (" -> " .. h.to) or ""),
					L.describe(action),
					L.habitText(rec) or ""
				)
			end
		end
		table.sort(lines)
		print(("BagTriage: %d items where your habit differs from TSM"):format(#lines))
		for _, line in ipairs(lines) do
			print(line)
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
frame:RegisterEvent("EQUIPMENT_SETS_CHANGED")
frame:RegisterEvent("PLAYER_REGEN_ENABLED")
frame:RegisterEvent("LOOT_READY")
for _, event in ipairs(ns.HABIT_EVENTS) do
	frame:RegisterEvent(event)
end
frame:RegisterUnitEvent("UNIT_SPELLCAST_SUCCEEDED", "player")
hooksecurefunc("SendMail", function(to)
	if ns.db then
		guard("sendMail", ns.onSendMail, to)
	end
end)
hooksecurefunc("DeleteCursorItem", function()
	ns.marks.destroy = GetTime()
end)
frame:SetScript("OnEvent", function(_, event, ...)
	-- onHabitEvent ignores the events it does not know
	if ns.db and event ~= "ADDON_LOADED" then
		guard("habits", ns.onHabitEvent, event, ...)
	end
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
	elseif event == "BAG_UPDATE_DELAYED" then
		guard("slots", ns.checkSlots)
	elseif event == "LOOT_READY" then
		guard("warmLoot", ns.warmLoot)
	elseif event == "SKILL_LINES_CHANGED" then
		guard("professions", ns.readProfessions)
		ns.refresh()
	elseif event == "EQUIPMENT_SETS_CHANGED" then
		guard("equipmentSets", ns.onSetsChanged)
	elseif event == "PLAYER_REGEN_ENABLED" then
		guard("hooks", ns.flushHooks)
	end
end)
