-- Pure decisions, no client calls: what TSM does with an item on this character, and the flag bookkeeping.
-- Core.lua feeds it what the client and TSM say; tests/logic_spec.lua feeds it tables.
local _, ns = ...

local L = {}
ns.Logic = L

L.SEP = "`"
L.BANK = "Bank"

-- kind -> badge letter, colour, words
L.KINDS = {
	keep = { badge = "K", color = { 0.55, 0.85, 1.00 }, words = "Keep" },
	bank = { badge = "B", color = { 0.95, 0.85, 0.35 }, words = "Bank" },
	mail = { badge = "M", color = { 0.85, 0.55, 1.00 }, words = "Mail" },
	post = { badge = "P", color = { 0.35, 0.95, 0.45 }, words = "Post" },
	sell = { badge = "S", color = { 0.75, 0.75, 0.75 }, words = "Sell" },
	disenchant = { badge = "D", color = { 1.00, 0.50, 0.85 }, words = "Disenchant" },
}

-- item classes (Enum.ItemClass) judged by price alone when TSM has them in no group: Weapon, Armor, Recipe.
-- The rest is left alone: quest items, consumables, and trade goods, which include profession tools (rods).
local GEAR = { [2] = true, [4] = true }
local RECIPE = 9

function L.split(path)
	local out = {}
	if type(path) ~= "string" then
		return out
	end
	for seg in (path .. L.SEP):gmatch("(.-)" .. L.SEP) do
		out[#out + 1] = seg
	end
	return out
end

local function isUnder(path, root)
	return path == root or path:sub(1, #root + 1) == root .. L.SEP
end

function L.underAny(path, roots)
	for _, root in ipairs(roots or {}) do
		if isUnder(path, root) then
			return true
		end
	end
	return false
end

-- The profession a group path belongs to: Materials`<Profession>, or any group under it. nil otherwise.
function L.professionOf(path, groups)
	if type(path) ~= "string" then
		return nil
	end
	local seg = L.split(path)
	if seg[1] ~= groups.materials or not seg[2] then
		return nil
	end
	for _, name in ipairs(groups.professions) do
		if name == seg[2] then
			return name
		end
	end
	return nil
end

-- The route of the enchanter group. On the enchanter it says Disenchant; everyone else mails it to the
-- enchanter, or to the Bank when no enchanter is known.
local function disenchantRoute(info, why)
	if info.isEnchanter then
		return { kind = "disenchant", why = why .. ": you are the enchanter" }
	end
	if not info.enchanter and info.role == "bank" then
		-- the Bank never mails to itself: it holds the item until an enchanter is known
		return { kind = "disenchant", why = why .. ": no enchanter known, hold it" }
	end
	return {
		kind = "disenchant",
		to = info.enchanter or L.BANK,
		why = why .. (info.enchanter and "" or ": no enchanter known"),
	}
end

-- An item in no TSM group. `loose` marks a Keep that is no TSM verdict, so no habit can disagree with it.
local function decideLoose(info, deWins, postOrSell)
	local function leave(why)
		return { kind = "keep", loose = true, why = why }
	end
	local gear = GEAR[info.class]
	if gear and (info.quality or 0) < 2 then
		return leave("plain gear or a tool")
	elseif not gear and info.class ~= RECIPE then
		return leave("not gear or a recipe")
	elseif deWins then
		return { kind = "disenchant", why = "worth more disenchanted" }
	end
	local action = postOrSell()
	if action.kind ~= "sell" then
		-- no group, so TSM's mail and post windows don't list it
		action.why = "worth auctioning, by hand: in no TSM group"
	elseif not info.vendor then
		return leave("no vendor buys it")
	elseif info.bound then
		action.why = "soulbound, the vendor pays most"
	else
		action.why = "the vendor pays enough"
	end
	return action
end

-- info: path (TSM group path or nil), class (Enum.ItemClass), vendor (whether a vendor buys it; these two are
-- read for items in no group), quality (0 = grey), role ("bank" | "character"), has (set of this
-- character's professions), postValue (copper or nil), deGain (copper by which disenchanting beats the
-- vendor, and the AH unless the item is soulbound, or nil), enchanter (name or nil), isEnchanter, groups.
-- deGain counts on the enchanter only: nobody mails gear to an alt to be disenchanted.
-- bound: this copy is soulbound, so it is never mailed to the Bank or posted. inUse: worn or in an equipment set.
-- Returns { kind, to, profession, why }; `to` is set for mail and for disenchant away from the enchanter.
function L.decide(info)
	local groups = info.groups
	local path = info.path
	if path and isUnder(path, groups.keep) then
		return { kind = "keep", why = "in " .. groups.keep }
	end
	if info.inUse then
		return { kind = "keep", inUse = true, why = "worn or in an equipment set" }
	end
	if info.quality == 0 then
		return { kind = "sell", why = "grey quality" }
	end
	local deWins = info.isEnchanter and type(info.deGain) == "number" and info.deGain >= 1
	local posts = type(info.postValue) == "number" and info.postValue >= 1
	if path and L.underAny(path, groups.stay) then
		return { kind = "keep", why = "stays with whoever bought it" }
	end
	-- one test for everything that leaves this character: worth posting goes to the Bank, the rest is sold
	local function postOrSell(prof)
		if info.bound then
			return { kind = "sell", profession = prof, why = "soulbound: can't be mailed or auctioned" }
		elseif not posts then
			return { kind = "sell", profession = prof, why = "no post price" }
		elseif info.role == "bank" then
			return { kind = "post", profession = prof, why = "post price set" }
		end
		return { kind = "mail", to = L.BANK, profession = prof, why = "post price set: the bank posts it" }
	end
	if not path then
		-- quest rewards and dungeon drops are in no group, and are most of what an enchanter disenchants
		return decideLoose(info, deWins, postOrSell)
	end
	if L.underAny(path, groups.toBank) then
		return postOrSell()
	end
	local prof = L.professionOf(path, groups)
	if prof then
		-- a dedicated crafter, when one is set, overrides the role table for its profession
		local crafter = info.crafter and info.crafter(prof)
		if crafter then
			if info.me and L.sameName(info.me, crafter) then
				return { kind = "bank", profession = prof, why = "you are the " .. prof .. " crafter" }
			end
			return { kind = "mail", to = crafter, profession = prof, why = crafter .. " is the " .. prof .. " crafter" }
		end
		local banks = info.role ~= "bank" and info.has and info.has[prof]
		if banks and not L.underAny(path, groups.sellOwn or {}) then
			return { kind = "bank", profession = prof, why = "you have " .. prof }
		end
		return postOrSell(prof)
	end
	if groups.toEnchanter and isUnder(path, groups.toEnchanter) then
		return disenchantRoute(info, "in " .. groups.toEnchanter)
	end
	if deWins then
		return { kind = "disenchant", why = "worth more disenchanted" }
	end
	return postOrSell()
end

-- Character names compare without case and without a realm suffix on either side.
function L.sameName(a, b)
	local function base(s)
		return (tostring(s):match("^([^%-]+)") or tostring(s)):lower()
	end
	return base(a) == base(b)
end

-- The crafter set for a profession in BagTriageDB.crafters, or nil (empty means none).
function L.crafterFor(crafters, prof)
	local c = crafters and crafters[prof]
	if type(c) == "string" and c ~= "" then
		return c
	end
	return nil
end

-- The full character name. On Forever UnitName returns the first name and the surname apart ("Ada",
-- "Vault"); TSM joins them with the client's surname separator. A nil or empty surname leaves the name alone.
function L.fullName(name, surname, sep)
	if type(surname) == "string" and surname ~= "" then
		return tostring(name) .. (sep or " ") .. surname
	end
	return name
end

-- "/bagtriage crafter <profession> <name>": the profession may be two words and the name may hold a space.
-- Returns profession, name (either nil when absent).
function L.parseCrafter(groups, rest)
	rest = tostring(rest or ""):gsub("^%s+", ""):gsub("%s+$", "")
	local lower = rest:lower()
	local best
	for _, prof in ipairs(groups.professions) do
		local p = prof:lower()
		if lower:sub(1, #p + 1) == p .. " " and (not best or #prof > #best) then
			best = prof
		end
	end
	if not best then
		return nil, nil
	end
	local name = rest:sub(#best + 2):gsub("^%s+", "")
	return best, name ~= "" and name or nil
end

-- Canonical profession name from what the user typed ("leatherworking", "first aid"), or nil.
function L.matchProfession(groups, typed)
	typed = tostring(typed or ""):lower()
	for _, name in ipairs(groups.professions) do
		if name:lower() == typed then
			return name
		end
	end
	return nil
end

function L.describe(action)
	local k = L.KINDS[action.kind]
	if action.kind == "mail" then
		return k.words .. " -> " .. tostring(action.to)
	end
	if action.kind == "disenchant" and action.to then
		return k.words .. ": mail -> " .. tostring(action.to)
	end
	return k.words
end

-- "Worth: disenchant 1g12s, vendor 41s (soulbound: no auction)"; the amounts come formatted. nil with no price.
function L.worthText(w)
	local parts = {}
	for _, key in ipairs({ "disenchant", "vendor", "auction" }) do
		if w[key] then
			parts[#parts + 1] = key .. " " .. w[key]
		end
	end
	if #parts == 0 then
		return nil
	end
	return "Worth: " .. table.concat(parts, ", ") .. (w.bound and " (soulbound: no auction)" or "")
end

-- ---------------------------------------------------------------------------------------------------------
-- Flags: BagTriageDB.flags["i:<itemID>"] = { want, from, role, at }. tools/tsm/flags.py in the scaffolding
-- reads this shape; keep it exactly.
-- ---------------------------------------------------------------------------------------------------------
function L.flagKey(itemID)
	return "i:" .. tostring(itemID)
end

-- from: the group path now, "" when the item is in no group.
function L.setFlag(flags, itemID, want, from, role, now)
	local key = L.flagKey(itemID)
	flags[key] = { want = want, from = from or "", role = role, at = now }
	return flags[key]
end

function L.clearFlag(flags, itemID)
	local key = L.flagKey(itemID)
	local had = flags[key] ~= nil
	flags[key] = nil
	return had
end

-- Drops the flag once TSM has the item where the flag wanted it. Returns the flag still standing, or nil,
-- and whether it was cleared now.
function L.reconcile(flags, itemID, path)
	local key = L.flagKey(itemID)
	local f = flags[key]
	if not f then
		return nil, false
	end
	if path ~= nil and f.want == path then
		flags[key] = nil
		return nil, true
	end
	return f, false
end

function L.count(t)
	local n = 0
	for _ in pairs(t or {}) do
		n = n + 1
	end
	return n
end

-- Who has a profession: another character of this account whose role is "character". Sorted by key, so
-- the answer is stable. self is skipped (this character would have the profession itself).
function L.holder(characters, self, prof)
	local keys = {}
	for key in pairs(characters or {}) do
		keys[#keys + 1] = key
	end
	table.sort(keys)
	for _, key in ipairs(keys) do
		local c = characters[key]
		if key ~= self and c.role ~= "bank" and type(c.professions) == "table" then
			for _, p in ipairs(c.professions) do
				if p == prof then
					return (key:match("^([^%-]+)")) or key
				end
			end
		end
	end
	return nil
end

-- ---------------------------------------------------------------------------------------------------------
-- Notes: free text the user writes in game for a later session with Claude. BagTriage only stores them.
-- ---------------------------------------------------------------------------------------------------------
L.NOTE_MAX = 255

-- Chat markup out, item links down to their [Name]: notes are read outside the game.
function L.plainText(s)
	s = s:gsub("|H.-|h(.-)|h", "%1")
	s = s:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|cn[^:]*:", ""):gsub("|r", "")
	s = s:gsub("|A.-|a", ""):gsub("|T.-|t", "")
	return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

-- The first item link's itemID in a typed note (Shift-click an item into /bagtriage note), or nil.
function L.noteItemID(s)
	return tonumber(s:match("|Hitem:(%d+)"))
end

-- Appends a note; item is { id, name, group, action } or nil. Returns the note, or nil for empty text.
function L.addNote(notes, text, item, char, at)
	if type(text) ~= "string" then
		return nil
	end
	text = L.plainText(text)
	if text == "" then
		return nil
	end
	if #text > L.NOTE_MAX then
		-- cut on bytes, then drop a trailing lead byte and its partial UTF-8 tail
		text = text:sub(1, L.NOTE_MAX):gsub("[\192-\255][\128-\191]*$", "")
	end
	local n = { text = text, char = char, at = at }
	if item then
		n.item = item
	end
	notes[#notes + 1] = n
	return n
end

-- The notes about one item, oldest first.
function L.notesFor(notes, itemID)
	local out = {}
	for _, n in ipairs(notes) do
		if n.item and n.item.id == itemID then
			out[#out + 1] = n
		end
	end
	return out
end

-- ---------------------------------------------------------------------------------------------------------
-- Habits: what the player really does with an item, per character. Core.lua diffs the bag counts and names
-- the action from the context (which window is open, what just happened); this part counts and judges.
-- BagTriageDB.habits["<Full Name>-<realm>"]["i:<itemID>"] = { n = { action = events }, q = { action = qty },
-- at = time of the last, to = { recipient = mails } }. tools/tsm/habits.py in the scaffolding reads this.
-- ---------------------------------------------------------------------------------------------------------
-- An action needs this many separate occasions before it counts as a habit (the user's rule: "used 3+ times
-- = Keep", the same bar for the rest).
L.HABIT_MIN = 3
-- A timed mark (delete, equip, quest turn-in, disenchant) names the next bag loss within this many seconds.
L.MARK_SECONDS = 3

L.ACTION_WORDS = {
	bank = "banked",
	mail = "mailed",
	use = "used",
	vendor = "vendored",
	post = "posted",
	trade = "traded",
	destroy = "destroyed",
	disenchant = "disenchanted",
	craft = "crafted with",
	quest = "turned in",
	equip = "equipped",
}
L.ACTION_ORDER =
	{ "use", "craft", "bank", "mail", "post", "vendor", "destroy", "disenchant", "trade", "quest", "equip" }

-- action -> the badge kind it argues for; trade, quest and equip argue for nothing
local HABIT_KIND = {
	use = "keep",
	craft = "bank",
	bank = "bank",
	mail = "mail",
	post = "post",
	vendor = "sell",
	destroy = "sell",
	disenchant = "disenchant",
}
-- tie-break between kinds with the same count: the safer verdict first (never sell what you use)
local KIND_ORDER = { "keep", "bank", "mail", "post", "disenchant", "sell" }

-- itemID -> how many fewer the bags hold now than before. Gains are not habits.
function L.losses(old, new)
	local out = {}
	for id, was in pairs(old or {}) do
		local now = new[id] or 0
		if now < was then
			out[id] = was - now
		end
	end
	return out
end

-- The action behind a bag loss. ctx.marks: action -> GetTime() of the mark; ctx.open: window -> true.
-- nil while the mailbox is open: the SendMail hook records mail at MAIL_SEND_SUCCESS, an attachment alone is
-- not a send.
-- Returns the action and the mark it used up (the caller clears that mark), or nil for a loss nothing explains.
-- ctx.closed: window -> GetTime() it closed; a window counts as open for MARK_SECONDS after, because the bag
-- update of a trade or a last craft lands after TRADE_CLOSED / TRADE_SKILL_CLOSE. "use" needs a player cast
-- (ctx.marks.cast): a potion, food, a bandage. A loss with no cast and no window (a drop, a guild bank deposit)
-- is not counted.
function L.attribute(ctx, now)
	local marks = ctx.marks or {}
	local function fresh(t)
		return t and now - t >= 0 and now - t <= L.MARK_SECONDS
	end
	for _, a in ipairs({ "destroy", "disenchant", "equip", "quest" }) do
		if fresh(marks[a]) then
			return a, a
		end
	end
	local open, closed = ctx.open or {}, ctx.closed or {}
	local function isOpen(w)
		return open[w] or fresh(closed[w])
	end
	if isOpen("mail") then
		return nil
	end
	if isOpen("auction") then
		return "post"
	elseif isOpen("merchant") then
		return "vendor"
	elseif isOpen("bank") then
		return "bank"
	elseif isOpen("trade") then
		return "trade"
	elseif isOpen("craft") then
		return "craft"
	end
	if fresh(marks.cast) then
		return "use", "cast"
	end
	return nil
end

-- Adds one occasion of `action` (qty items) to an item's record. Returns the record.
function L.record(habits, key, action, qty, now, to)
	local r = habits[key]
	if type(r) ~= "table" then
		r = { n = {}, q = {} }
		habits[key] = r
	end
	r.n = r.n or {}
	r.q = r.q or {}
	r.n[action] = (r.n[action] or 0) + 1
	r.q[action] = (r.q[action] or 0) + (tonumber(qty) or 1)
	r.at = now
	if to and to ~= "" then
		r.to = r.to or {}
		r.to[to] = (r.to[to] or 0) + 1
	end
	return r
end

-- The recipient mailed most often (sorted by name on a tie, so the answer is stable).
local function topRecipient(to)
	local best, bestN
	for name, n in pairs(to or {}) do
		if not bestN or n > bestN or (n == bestN and name < best) then
			best, bestN = name, n
		end
	end
	return best
end

-- The habit a record shows: { kind, n, to } for the kind with the most occasions once it reaches HABIT_MIN,
-- or nil. Vendor and destroy add up to sell, bank and craft to bank.
function L.habit(rec)
	if type(rec) ~= "table" or type(rec.n) ~= "table" then
		return nil
	end
	local sums = {}
	for action, n in pairs(rec.n) do
		local kind = HABIT_KIND[action]
		if kind then
			sums[kind] = (sums[kind] or 0) + n
		end
	end
	local best, bestN
	for _, kind in ipairs(KIND_ORDER) do
		local n = sums[kind] or 0
		if n >= L.HABIT_MIN and (not bestN or n > bestN) then
			best, bestN = kind, n
		end
	end
	if not best then
		return nil
	end
	return { kind = best, n = bestN, to = best == "mail" and topRecipient(rec.to) or nil }
end

-- Whether a habit disagrees with what TSM does (an L.decide result). info: role, isBank(name) -> bool.
function L.habitDiffers(h, tsm, info)
	if not h or not tsm then
		return false
	end
	info = info or {}
	local k = tsm.kind
	-- left alone for want of a rule: no TSM action to disagree with
	if tsm.loose then
		return false
	end
	if h.kind == "keep" then
		return k ~= "keep" and k ~= "bank"
	elseif h.kind == "bank" then
		-- the Bank character stores what it will post later: that is staging, not a disagreement
		if info.role == "bank" and k == "post" then
			return false
		end
		return k ~= "keep" and k ~= "bank"
	elseif h.kind == "sell" then
		return k ~= "sell"
	elseif h.kind == "post" then
		return not (k == "post" or (k == "mail" and tsm.to == L.BANK))
	elseif h.kind == "disenchant" then
		return k ~= "disenchant"
	elseif h.kind == "mail" then
		if (k ~= "mail" and k ~= "disenchant") or not tsm.to or not h.to then
			return true
		end
		if L.sameName(tsm.to, h.to) then
			return false
		end
		return not (tsm.to == L.BANK and info.isBank and info.isBank(h.to))
	end
	return false
end

-- "You: used 4, banked 1", in a fixed order; nil for an empty record.
function L.habitText(rec)
	if type(rec) ~= "table" or type(rec.n) ~= "table" then
		return nil
	end
	local parts = {}
	for _, a in ipairs(L.ACTION_ORDER) do
		local n = rec.n[a]
		if n and n > 0 then
			parts[#parts + 1] = ("%s %d"):format(L.ACTION_WORDS[a], n)
		end
	end
	if #parts == 0 then
		return nil
	end
	return "You: " .. table.concat(parts, ", ")
end

-- How short of space the bags are (0 room, 1 at or under the threshold, 2 full), and whether that is worse than
-- `last`, the level the delete list was last opened at. So the list opens once as the bags run low and once
-- more when they are full; closing it holds until there is room again. No threshold means off.
function L.lowSlots(last, free, threshold)
	local level = 0
	if threshold and free <= threshold then
		level = free == 0 and 2 or 1
	end
	return level, level > (last or 0)
end

-- The argument of /bagtriage slots: a whole number from 0 to 50, false for "off", nil for anything else.
function L.parseSlots(text)
	text = (text or ""):lower()
	if text == "off" then
		return false
	end
	local n = text:match("^%d+$") and tonumber(text)
	return n and n <= 50 and n or nil
end

-- Whether a name is a character with the Bank role in BagTriageDB.characters.
function L.isBankName(characters, name)
	for key, c in pairs(characters or {}) do
		if type(c) == "table" and c.role == "bank" and L.sameName(key, name) then
			return true
		end
	end
	return false
end

-- The menu's tree from a flat list of TSM paths: { name, path, children = {} } nodes, sorted by name.
function L.tree(paths)
	local root = { children = {}, byName = {} }
	local sorted = {}
	for _, p in ipairs(paths) do
		sorted[#sorted + 1] = p
	end
	table.sort(sorted)
	for _, p in ipairs(sorted) do
		local node = root
		local acc
		for _, seg in ipairs(L.split(p)) do
			acc = acc and (acc .. L.SEP .. seg) or seg
			local child = node.byName[seg]
			if not child then
				child = { name = seg, path = acc, children = {}, byName = {} }
				node.byName[seg] = child
				node.children[#node.children + 1] = child
			end
			node = child
		end
	end
	return root
end
