-- The addon loaded against the mock: badges through the Baganator widget, the menu flagging an item,
-- the flag clearing itself, role and selftest.
local mock = require("tests.wow_mock")

local function details(id, quality)
	return { itemID = id, itemLink = "i:" .. id .. ":link", quality = quality or 1 }
end

describe("BagTriage", function()
	local M, ns

	before_each(function()
		M = mock.install()
		M.groups["i:2318"] = "Materials`Leatherworking"
		M.groups["i:4306"] = "Materials`Tailoring"
		M.groups["i:9999"] = "BoE gear"
		M.prices["i:2318"], M.prices["i:4306"], M.prices["i:9999"] = 10, 10, 5000
		ns = M.loadAddon(".", nil)
	end)

	local function badge(id, quality)
		local w = M.widgets.bagtriage
		local text = M.widget()
		local shown = w.onUpdate(text, details(id, quality))
		return shown and text:GetText() or nil
	end

	it("registers both corner widgets with default corners", function()
		assert.equal("top_left", M.widgets.bagtriage.pos.corner)
		assert.equal("top_right", M.widgets.bagtriage_flag.pos.corner)
		assert.is_true(ns.widgetsRegistered)
	end)

	it("reads professions and defaults to the character role", function()
		assert.equal("character", ns.role())
		assert.same({ "Leatherworking", "Skinning" }, ns.me().professions)
	end)

	it("badges by role", function()
		assert.equal("B", badge(2318))
		assert.equal("M", badge(4306))
		assert.equal("M", badge(9999))
		assert.equal("K", badge(1234)) -- no group, no class: left alone
		assert.equal("S", badge(1234, 0))
		SlashCmdList.BAGTRIAGE("bank")
		assert.equal("bank", ns.role())
		assert.equal("P", badge(2318))
		assert.equal("P", badge(9999))
	end)

	it("sets and clears a crafter with /bagtriage crafter", function()
		assert.equal("M", badge(4306)) -- Tailoring, worth posting: to the bank
		SlashCmdList.BAGTRIAGE("crafter tailoring Testchar")
		assert.equal("Testchar", BagTriageDB.crafters.Tailoring)
		assert.equal("B", badge(4306))
		SlashCmdList.BAGTRIAGE("crafter Leatherworking Stitch")
		assert.equal("M", badge(2318)) -- has Leatherworking, but Stitch crafts it
		SlashCmdList.BAGTRIAGE("crafter first aid Medic")
		assert.equal("Medic", BagTriageDB.crafters["First Aid"])
		SlashCmdList.BAGTRIAGE("crafter Leatherworking none")
		assert.is_nil(BagTriageDB.crafters.Leatherworking)
		assert.equal("B", badge(2318))
		SlashCmdList.BAGTRIAGE("crafter nonsense Bob")
		assert.is_nil(BagTriageDB.crafters.nonsense)
	end)

	it("hides the badge without TSM and says so", function()
		_G.TSM_API = nil
		assert.is_nil(badge(2318))
		assert.equal("TSM_API absent: badges hidden", ns.status())
	end)

	it("hooks the item button once and opens the menu on Alt+Right-click only", function()
		local button = M.widget()
		M.widgets.bagtriage.onInit(button)
		M.widgets.bagtriage.onInit(button)
		assert.equal(1, ns.counters.hooked)
		button.BGR = details(2318)
		button._hookOnClick(button, "RightButton")
		assert.equal(0, #M.menus)
		M.alt = true
		button._hookOnClick(button, "LeftButton")
		assert.equal(0, #M.menus)
		button._hookOnClick(button, "RightButton")
		assert.equal(1, #M.menus)
	end)

	it("waits out combat before hooking", function()
		M.combat = true
		local button = M.widget()
		M.widgets.bagtriage.onInit(button)
		assert.is_nil(rawget(button, "_hookOnClick"))
		M.combat = false
		M.fire("PLAYER_REGEN_ENABLED")
		assert.is_not_nil(rawget(button, "_hookOnClick"))
	end)

	it("flags from the menu, shows the mark, and clears once TSM agrees", function()
		local root = M.menuDesc()
		ns.buildMenu(root, details(9999))
		local wrong
		for _, item in ipairs(root.items) do
			if item.text == "TSM: wrong category..." then
				wrong = item
			end
		end
		assert.is_not_nil(wrong)
		-- Materials has children: its submenu, then "This group", then Leatherworking
		local mats
		for _, item in ipairs(wrong.items) do
			if item.text == "Materials" then
				mats = item
			end
		end
		local lw
		for _, item in ipairs(mats.items) do
			if item.text == "Leatherworking" then
				lw = item
			end
		end
		lw.fn()
		local f = BagTriageDB.flags["i:9999"]
		assert.same({ want = "Materials`Leatherworking", from = "BoE gear", role = "character", at = 1700000000 }, f)
		local mark = M.widget()
		assert.is_true(M.widgets.bagtriage_flag.onUpdate(mark, details(9999)))
		assert.equal("!", mark:GetText())

		-- the user moves it in TSM; the next look clears the flag
		M.groups["i:9999"] = "Materials`Leatherworking"
		M.tsmCallback()
		assert.is_false(M.widgets.bagtriage_flag.onUpdate(M.widget(), details(9999)))
		assert.is_nil(BagTriageDB.flags["i:9999"])
		assert.equal(1, ns.counters.flagsCleared)
	end)

	it("keys a Forever character by first name and surname, and drops schema 1 entries", function()
		M = mock.install()
		M.name, M.surname = "Ada", "Vault"
		ns = M.loadAddon(".", { characters = { ["Ada-"] = { role = "bank", professions = {} } } })
		assert.equal("Ada Vault", ns.playerName())
		assert.is_nil(BagTriageDB.characters["Ada-"])
		assert.equal("character", ns.role())
		SlashCmdList.BAGTRIAGE("bank")
		assert.equal("bank", BagTriageDB.characters["Ada Vault-TestRealm"].role)
		assert.equal(2, BagTriageDB.schema)
	end)

	it("sets a crafter whose name holds a space", function()
		SlashCmdList.BAGTRIAGE("crafter enchanting Ada Dust")
		assert.equal("Ada Dust", BagTriageDB.crafters.Enchanting)
		SlashCmdList.BAGTRIAGE("crafter first aid Ada Medic")
		assert.equal("Ada Medic", BagTriageDB.crafters["First Aid"])
	end)

	it("records a disenchant win but mails as usual on a character without Enchanting", function()
		M.classes[9999] = 4
		M.dewins["i:9999"] = 66
		BagTriageDB.characters["Ada Dust-TestRealm"] = { role = "character", professions = { "Enchanting" } }
		ns.refresh()
		assert.equal("M", badge(9999, 2))
		local rec = BagTriageDB.disenchant["i:9999"]
		assert.is_true(rec.win)
		assert.equal(66, rec.gain)
		assert.equal("BoE gear", rec.from)
		-- in the enchanter group and no longer winning: `from` keeps the original group
		M.groups["i:9999"] = "To the enchanter"
		M.dewins["i:9999"] = nil
		ns.refresh()
		assert.equal("D", badge(9999, 2))
		rec = BagTriageDB.disenchant["i:9999"]
		assert.is_false(rec.win)
		assert.equal("BoE gear", rec.from)
	end)

	it("never records Keep or Materials items, and keeps from empty for items found in the group", function()
		M.classes[5555], M.classes[6666], M.classes[7777] = 4, 4, 4
		M.groups["i:5555"] = "Keep (never post)"
		M.groups["i:6666"] = "Materials`Enchanting"
		M.groups["i:7777"] = "To the enchanter"
		M.dewins["i:5555"], M.dewins["i:6666"], M.dewins["i:7777"] = 500, 500, 500
		ns.refresh()
		badge(5555, 4)
		badge(6666, 2)
		badge(7777, 2)
		assert.is_nil(BagTriageDB.disenchant["i:5555"])
		assert.is_nil(BagTriageDB.disenchant["i:6666"])
		assert.equal("", BagTriageDB.disenchant["i:7777"].from)
	end)

	it("never badges D on a white weapon", function()
		M.classes[9999] = 2
		M.dewins["i:9999"] = 66
		ns.refresh()
		assert.equal("M", badge(9999, 1))
	end)

	it("ignores dewins on items that are not weapons or armor", function()
		M.dewins["i:9999"] = 500 -- e.g. a prospecting value: not ours
		ns.refresh()
		assert.equal("M", badge(9999, 2))
		assert.is_nil(BagTriageDB.disenchant["i:9999"])
	end)

	it("says Disenchant on the enchanter itself", function()
		M = mock.install()
		M.professions = { "Enchanting", "Tailoring" }
		M.groups["i:9999"] = "BoE gear"
		M.classes[9999] = 2
		M.dewins["i:9999"] = 10
		ns = M.loadAddon(".", nil)
		local action = ns.evaluate(9999, nil, 2)
		assert.equal("disenchant", action.kind)
		assert.is_nil(action.to)
	end)

	it("badges D on the enchanter's soulbound, ungrouped gear, but not while worn", function()
		M = mock.install()
		M.professions = { "Enchanting", "Tailoring" }
		M.classes[8888] = 2
		M.debound["i:8888"] = 3600 -- beats the vendor; dewins says nothing
		ns = M.loadAddon(".", nil)
		assert.equal("disenchant", ns.evaluate(8888, nil, 3, true).kind)
		assert.equal("sell", ns.evaluate(8888, nil, 3, false).kind)
		_G.C_Item.GetItemQualityByID = function()
			return 3
		end
		local lines = {}
		local tooltip = {
			AddLine = function(_, text)
				lines[#lines + 1] = text
			end,
		}
		local data = { id = 8888, lines = { { leftText = "Test Scepter" }, { leftText = "Soulbound" } } }
		M.tooltipHook(tooltip, data)
		assert.equal("BagTriage: Disenchant (worth more disenchanted)", lines[1])
		M.equipped[8888] = true
		assert.equal("keep", ns.evaluate(8888, nil, 3, true).kind)
		lines = {}
		M.tooltipHook(tooltip, data)
		assert.equal("BagTriage: Keep (worn or in an equipment set)", lines[1])
		data.id = 7777
		lines = {}
		M.tooltipHook(tooltip, data)
		assert.equal("BagTriage: Keep (not gear or a recipe)", lines[1])
	end)

	it("keeps gear in an equipment set, and follows the sets when they change", function()
		M = mock.install()
		M.professions = { "Enchanting", "Tailoring" }
		M.groups["i:9999"] = "BoE gear"
		M.prices["i:9999"] = 5000
		M.classes[8888], M.classes[9999] = 4, 4
		M.debound["i:8888"] = 3600
		ns = M.loadAddon(".", nil)
		-- no sets reported yet: must not be remembered as "in no set"
		assert.equal("disenchant", ns.evaluate(8888, nil, 2, true).kind)
		M.sets = { [0] = { [11] = 8888, [15] = 9999 } }
		assert.equal("keep", ns.evaluate(8888, nil, 2, true).kind)
		assert.equal("keep", ns.evaluate(9999, nil, 2, true).kind)
		M.sets = { [0] = { [15] = 9999 } }
		M.fire("EQUIPMENT_SETS_CHANGED")
		assert.equal("disenchant", ns.evaluate(8888, nil, 2, true).kind)
	end)

	it("never badges M on a soulbound copy with a post price", function()
		local w = M.widgets.bagtriage
		local text = M.widget()
		local d = details(9999, 2)
		w.onUpdate(text, d)
		assert.equal("M", text:GetText())
		d.isBound = true
		w.onUpdate(text, d)
		assert.equal("S", text:GetText())
	end)

	it("saves a note from the menu with what BagTriage showed for the item", function()
		local root = M.menuDesc()
		ns.buildMenu(root, details(9999))
		local add
		for _, item in ipairs(root.items) do
			if item.text == "Add a note for Claude..." then
				add = item
			end
		end
		assert.is_not_nil(add)
		add.fn()
		local p = M.popups[1]
		assert.equal("BAGTRIAGE_NOTE", p.which)
		assert.equal(9999, p.data.id)
		assert.equal("BoE gear", p.data.group)
		assert.truthy(p.data.action:find("^Mail"))

		-- the user types and presses Enter
		local dialog = {
			Hide = function(self)
				self.hidden = true
			end,
		}
		local box = {
			GetText = function()
				return "  should be Keep, it is my offhand  "
			end,
			GetParent = function()
				return dialog
			end,
		}
		StaticPopupDialogs.BAGTRIAGE_NOTE.EditBoxOnEnterPressed(box, p.data)
		assert.is_true(dialog.hidden)
		local n = BagTriageDB.notes[1]
		assert.equal("should be Keep, it is my offhand", n.text)
		assert.equal("Testchar", n.char)
		assert.equal(9999, n.item.id)

		-- the menu and the tooltip show it
		root = M.menuDesc()
		ns.buildMenu(root, details(9999))
		local shown
		for _, item in ipairs(root.items) do
			if item.title == "Note: should be Keep, it is my offhand" then
				shown = true
			end
		end
		assert.is_true(shown)
		local lines = {}
		M.tooltipHook({
			AddLine = function(_, l)
				lines[#lines + 1] = l
			end,
		}, { id = 9999 })
		assert.equal("Note: should be Keep, it is my offhand", lines[#lines])
	end)

	it("takes notes from /bagtriage note, lists and clears them", function()
		SlashCmdList.BAGTRIAGE("note")
		assert.equal(0, #BagTriageDB.notes)
		SlashCmdList.BAGTRIAGE("note the Post badge is wrong for bags")
		SlashCmdList.BAGTRIAGE("note |cff1eff00|Hitem:2318::::::::60:::::|h[Light Leather]|h|r goes to the crafter")
		assert.equal(2, #BagTriageDB.notes)
		assert.is_nil(BagTriageDB.notes[1].item)
		local n = BagTriageDB.notes[2]
		assert.equal("[Light Leather] goes to the crafter", n.text)
		assert.equal(2318, n.item.id)
		assert.equal("Materials`Leatherworking", n.item.group)
		assert.equal("Light Leather", n.item.name)
		M.chat = {}
		SlashCmdList.BAGTRIAGE("notes")
		assert.equal("BagTriage: 2 notes", M.chat[1])
		assert.equal("  1. the Post badge is wrong for bags", M.chat[2])
		assert.equal("  2. [Light Leather] goes to the crafter", M.chat[3])
		SlashCmdList.BAGTRIAGE("notes clear")
		assert.equal(0, #BagTriageDB.notes)
	end)

	it("keeps notes across a reload", function()
		local saved = { notes = { { text = "x", char = "A", at = 1 } } }
		ns = M.loadAddon(".", saved)
		assert.equal("x", BagTriageDB.notes[1].text)
	end)

	describe("the delete list on low bag space", function()
		local shown, blocked

		before_each(function()
			shown, blocked = false, false
			_G.DCIFrame = {
				IsShown = function()
					return shown
				end,
			}
			SlashCmdList.DCI = function()
				shown = not shown and not blocked
			end
		end)

		local function bags(free)
			M.free[0] = free
			M.fire("BAG_UPDATE_DELAYED")
		end

		it("does nothing until a number is set", function()
			bags(0)
			assert.is_false(shown)
			assert.equal("off", ns.slots.state)
		end)

		it("opens at the number and stays open while items are deleted", function()
			SlashCmdList.BAGTRIAGE("slots 5")
			assert.equal(5, BagTriageDB.lowSlots)
			bags(6)
			assert.is_false(shown)
			bags(5)
			assert.is_true(shown)
			for free = 6, 9 do
				bags(free)
				assert.is_true(shown)
			end
			bags(4)
			assert.is_true(shown) -- already open: not toggled shut
		end)

		it("stays closed once closed, until the bags are full or had room again", function()
			SlashCmdList.BAGTRIAGE("slots 5")
			bags(5)
			shown = false
			bags(4)
			assert.is_false(shown)
			bags(0)
			assert.is_true(shown)
			shown = false
			bags(1)
			bags(0)
			assert.is_false(shown)
			bags(6)
			bags(5)
			assert.is_true(shown)
		end)

		it("opens at once when the number is set with the bags already low, and turns off", function()
			M.free[0] = 3
			SlashCmdList.BAGTRIAGE("slots 5")
			assert.is_true(shown)
			SlashCmdList.BAGTRIAGE("slots off")
			assert.is_nil(BagTriageDB.lowSlots)
			shown = false
			bags(0)
			assert.is_false(shown)
		end)

		it("rejects a bad number and keeps the old one", function()
			SlashCmdList.BAGTRIAGE("slots 5")
			for _, bad in ipairs({ "-1", "2.5", "99", "many" }) do
				SlashCmdList.BAGTRIAGE("slots " .. bad)
				assert.equal(5, BagTriageDB.lowSlots)
			end
		end)

		it("counts only bags that take any item", function()
			M.free = { [0] = 2, [1] = 3, [2] = 10, [5] = 30 }
			M.family[2] = 1 -- a quiver
			assert.equal(5, ns.freeSlots())
		end)

		it("tries again when the window was kept shut, as in combat", function()
			blocked = true
			SlashCmdList.BAGTRIAGE("slots 5")
			bags(5)
			assert.equal("DeleteCheapestItem did not open its window", ns.slots.state)
			blocked = false
			bags(5)
			assert.is_true(shown)
		end)

		it("says so when DeleteCheapestItem is missing or the count is secret", function()
			SlashCmdList.DCI, _G.DCIFrame = nil, nil
			M.free[0] = 1
			SlashCmdList.BAGTRIAGE("slots 5")
			assert.equal("DeleteCheapestItem not loaded", ns.slots.state)
			_G.issecretvalue = function()
				return true
			end
			ns.checkSlots()
			assert.equal("free slots are secret right now", ns.slots.state)
		end)
	end)

	it("writes the selftest", function()
		SlashCmdList.BAGTRIAGE("note one")
		badge(2318)
		BagTriageDB.flags["i:1"] = { want = "A", from = "", role = "bank", at = 1 }
		local st = ns.selftest.snapshot("test")
		assert.equal("0.7.0", st.version)
		assert.equal(1, st.notes)
		assert.equal(0, st.disenchant.recorded)
		assert.is_true(st.tsm.found)
		assert.is_true(st.baganator.found)
		assert.is_true(st.baganator.badgeActive)
		assert.equal("character", st.role)
		assert.equal(1, st.badges)
		assert.equal(1, st.flags)
		assert.equal("ok", st.status)
	end)
end)
