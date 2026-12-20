-- Habits: the pure counting and judging (Logic.lua), then the recorder in Core.lua against the mock.
local mock = require("tests.wow_mock")

local function logic()
	local ns = {}
	assert(loadfile("Groups.lua"))("BagTriage", ns)
	assert(loadfile("Logic.lua"))("BagTriage", ns)
	return ns.Logic
end

describe("habit logic", function()
	local L = logic()

	local function rec(n, to)
		return { n = n, q = {}, to = to }
	end

	it("names a bag loss by the marks first, then the open window, then a cast", function()
		-- nothing explains it (a drop, a guild bank deposit): not counted
		assert.is_nil(L.attribute({}, 10))
		assert.same({ "use", "cast" }, { L.attribute({ marks = { cast = 9 } }, 10) })
		assert.equal("bank", L.attribute({ open = { bank = true } }, 10))
		assert.equal("vendor", L.attribute({ open = { merchant = true }, marks = { cast = 9 } }, 10))
		assert.equal("post", L.attribute({ open = { auction = true } }, 10))
		assert.equal("craft", L.attribute({ open = { craft = true } }, 10))
		assert.is_nil(L.attribute({ open = { mail = true } }, 10))
		assert.same({ "destroy", "destroy" }, { L.attribute({ open = { bank = true }, marks = { destroy = 9 } }, 10) })
		-- a mark older than MARK_SECONDS no longer counts
		assert.is_nil(L.attribute({ marks = { destroy = 1, cast = 1 } }, 10))
	end)

	it("keeps a window open a moment after it closes", function()
		assert.equal("trade", L.attribute({ closed = { trade = 9 } }, 10))
		assert.equal("craft", L.attribute({ closed = { craft = 9 }, marks = { cast = 9 } }, 10))
		assert.is_nil(L.attribute({ closed = { trade = 1 } }, 10))
	end)

	it("counts only losses", function()
		assert.same({ [1] = 2, [3] = 5 }, L.losses({ [1] = 5, [2] = 1, [3] = 5 }, { [1] = 3, [2] = 4 }))
	end)

	it("records occasions, quantities and recipients", function()
		local h = {}
		L.record(h, "i:1", "mail", 20, 100, "Bank Alt")
		L.record(h, "i:1", "mail", 5, 200, "Bank Alt")
		assert.same({ mail = 2 }, h["i:1"].n)
		assert.same({ mail = 25 }, h["i:1"].q)
		assert.same({ ["Bank Alt"] = 2 }, h["i:1"].to)
		assert.equal(200, h["i:1"].at)
	end)

	it("needs three occasions before a habit counts (used 3+ = Keep)", function()
		assert.is_nil(L.habit(rec({ use = 2 })))
		assert.equal("keep", L.habit(rec({ use = 3 })).kind)
		-- vendor and destroy add up to sell
		assert.equal("sell", L.habit(rec({ vendor = 2, destroy = 1 })).kind)
		-- trade, quest and equip argue for nothing
		assert.is_nil(L.habit(rec({ trade = 9, quest = 9, equip = 9 })))
	end)

	it("picks the kind with the most occasions, the safer one on a tie", function()
		assert.equal("bank", L.habit(rec({ use = 3, bank = 4 })).kind)
		assert.equal("keep", L.habit(rec({ use = 3, vendor = 3 })).kind)
		local h = L.habit(rec({ mail = 4 }, { Zed = 2, Ann = 2 }))
		assert.equal("mail", h.kind)
		assert.equal("Ann", h.to)
	end)

	it("judges a habit against TSM's action", function()
		local keep = { kind = "keep" }
		assert.is_true(L.habitDiffers(keep, { kind = "post" }, {}))
		assert.is_false(L.habitDiffers(keep, { kind = "keep" }, {}))
		assert.is_false(L.habitDiffers(keep, { kind = "bank" }, {}))
		assert.is_true(L.habitDiffers({ kind = "sell" }, { kind = "mail", to = "Bank" }, {}))
		-- the Bank stores what it posts later
		assert.is_false(L.habitDiffers({ kind = "bank" }, { kind = "post" }, { role = "bank" }))
		assert.is_true(L.habitDiffers({ kind = "bank" }, { kind = "post" }, { role = "character" }))
		-- posting yourself what TSM mails to the bank to post is the same outcome
		assert.is_false(L.habitDiffers({ kind = "post" }, { kind = "mail", to = L.BANK }, {}))
		assert.is_false(L.habitDiffers({ kind = "mail", to = "Leman" }, { kind = "mail", to = "leman" }, {}))
		assert.is_true(L.habitDiffers({ kind = "mail", to = "Leman" }, { kind = "mail", to = "Ann" }, {}))
		local isBank = function(name)
			return name == "Agent Ick"
		end
		assert.is_false(L.habitDiffers({ kind = "mail", to = "Agent Ick" }, { kind = "mail", to = L.BANK }, {
			isBank = isBank,
		}))
		assert.is_false(L.habitDiffers(nil, { kind = "post" }, {}))
		-- no TSM group, no TSM action to disagree with
		assert.is_false(L.habitDiffers(keep, { kind = "unknown" }, {}))
		assert.is_false(L.habitDiffers({ kind = "sell" }, { kind = "unknown" }, {}))
		-- banking yourself what TSM mails to the Bank character is a disagreement worth a dot
		assert.is_true(L.habitDiffers({ kind = "bank" }, { kind = "mail", to = L.BANK }, { role = "character" }))
	end)

	it("says what you did in a fixed order", function()
		assert.equal("You: used 4, banked 1", L.habitText(rec({ bank = 1, use = 4 })))
		assert.is_nil(L.habitText(rec({})))
	end)

	it("knows the Bank characters by full name", function()
		local chars = { ["Agent Ick-"] = { role = "bank" }, ["Leman Foo-"] = { role = "character" } }
		assert.is_true(L.isBankName(chars, "Agent Ick"))
		assert.is_false(L.isBankName(chars, "Leman Foo"))
	end)
end)

describe("habit recorder", function()
	local M, ns
	local POTION, HIDE, SWORD = 118, 2318, 9999

	before_each(function()
		M = mock.install()
		M.groups["i:118"] = "Consumables"
		M.prices["i:118"] = 500
		M.groups["i:2318"] = "Materials`Leatherworking"
		M.groups["i:9999"] = "BoE gear"
		M.prices["i:9999"] = 5000
		M.bags[0] = { { POTION, 5 }, { HIDE, 20 }, { SWORD, 1 } }
		ns = M.loadAddon(".", nil)
		M.fire("BAG_UPDATE_DELAYED") -- baseline
	end)

	local function mine()
		return BagTriageDB.habits["Testchar-TestRealm"]
	end

	local function setCount(slot, n)
		M.bags[0][slot][2] = n
		M.fire("BAG_UPDATE_DELAYED")
	end

	-- drinks: the client fires the cast, then the bag update
	local function drink(slot, n)
		M.fire("UNIT_SPELLCAST_SUCCEEDED", "player", "cast-guid", 441)
		setCount(slot, n)
	end

	local function dot(id)
		return M.widgets.bagtriage_habit.onUpdate(M.widget(), { itemID = id, itemLink = "i:" .. id, quality = 1 })
	end

	it("takes the first scan as the baseline and records nothing", function()
		assert.is_nil(mine())
		assert.equal("bottom_left", M.widgets.bagtriage_habit.pos.corner)
	end)

	it("records a potion drunk with nothing open as use, and dots it after three", function()
		drink(1, 4)
		drink(1, 3)
		assert.equal(2, mine()["i:118"].n.use)
		assert.is_false(dot(POTION))
		-- a loss with no cast and no window (dropped) is not a use, and the cast mark was used up
		setCount(1, 2)
		assert.equal(2, mine()["i:118"].n.use)
		drink(1, 1)
		assert.equal(3, mine()["i:118"].n.use)
		-- Consumables with a post price: TSM mails it to the bank, you drink it
		assert.is_true(dot(POTION))
		local tip = { lines = {} }
		function tip:AddLine(s)
			self.lines[#self.lines + 1] = s
		end
		M.tooltipHook(tip, { id = POTION })
		assert.truthy(table.concat(tip.lines, "\n"):find("You: used 3", 1, true))
		assert.truthy(table.concat(tip.lines, "\n"):find("Your habit: Keep. TSM says Mail -> Bank.", 1, true))
	end)

	it("names the loss by the open window", function()
		M.fire("BANKFRAME_OPENED")
		setCount(2, 0)
		M.fire("BANKFRAME_CLOSED")
		assert.equal(1, mine()["i:2318"].n.bank)
		M.fire("MERCHANT_SHOW")
		setCount(1, 4)
		M.fire("MERCHANT_CLOSED")
		assert.equal(1, mine()["i:118"].n.vendor)
	end)

	it("knows the windows from the interaction manager too", function()
		_G.Enum.PlayerInteractionType = { Merchant = 5, Banker = 8 }
		M.fire("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", 8)
		setCount(1, 4)
		M.fire("PLAYER_INTERACTION_MANAGER_FRAME_HIDE", 8)
		M.clock = M.clock + 10
		drink(1, 3)
		assert.same({ bank = 1, use = 1 }, mine()["i:118"].n)
	end)

	it("counts a trade whose bag update lands after TRADE_CLOSED", function()
		M.fire("TRADE_SHOW")
		M.fire("TRADE_CLOSED")
		setCount(2, 10)
		assert.same({ trade = 1 }, mine()["i:2318"].n)
	end)

	it("records a send answered after the mailbox closed", function()
		M.fire("MAIL_SHOW")
		M.sendItems[1] = { HIDE, 20 }
		M.call("SendMail", "Leman Foo", "subject", "")
		M.fire("MAIL_CLOSED")
		M.fire("MAIL_SEND_SUCCESS")
		assert.same({ mail = 1 }, mine()["i:2318"].n)
	end)

	it("drops a send nobody answered before pairing the next one", function()
		M.sendItems[1] = { POTION, 1 }
		M.call("SendMail", "Old Send", "s", "")
		M.clock = M.clock + 60
		M.sendItems[1] = { HIDE, 20 }
		M.call("SendMail", "Leman Foo", "s", "")
		M.fire("MAIL_SEND_SUCCESS")
		assert.is_nil(mine()["i:118"])
		assert.same({ ["Leman Foo"] = 1 }, mine()["i:2318"].to)
	end)

	it("records mail at MAIL_SEND_SUCCESS with the recipient, not the attachment", function()
		M.fire("MAIL_SHOW")
		setCount(2, 0) -- attached: no record
		assert.is_nil(mine() and mine()["i:2318"])
		M.sendItems[1] = { HIDE, 20 }
		M.call("SendMail", "Leman Foo", "subject", "")
		M.fire("MAIL_SEND_SUCCESS")
		assert.same({ mail = 1 }, mine()["i:2318"].n)
		assert.same({ mail = 20 }, mine()["i:2318"].q)
		assert.same({ ["Leman Foo"] = 1 }, mine()["i:2318"].to)
	end)

	it("drops a failed send", function()
		M.fire("MAIL_SHOW")
		M.sendItems[1] = { HIDE, 20 }
		M.call("SendMail", "Leman Foo", "subject", "")
		M.fire("MAIL_FAILED")
		assert.is_nil(mine() and mine()["i:2318"])
		assert.equal(1, ns.counters.mailsFailed)
	end)

	it("calls a deleted item destroyed and unequipped gear equipped", function()
		M.call("DeleteCursorItem")
		setCount(1, 4)
		assert.equal(1, mine()["i:118"].n.destroy)
		M.clock = M.clock + 10
		M.fire("PLAYER_EQUIPMENT_CHANGED", 16, false)
		setCount(3, 0)
		assert.equal(1, mine()["i:9999"].n.equip)
		-- the equip mark was used up: a potion drunk right after is a use, not an equip
		drink(1, 3)
		assert.equal(1, mine()["i:118"].n.use)
	end)

	it("ignores the login burst of equipment events", function()
		M = mock.install()
		M.bags[0] = { { POTION, 5 } }
		ns = M.loadAddon(".", nil)
		M.fire("PLAYER_EQUIPMENT_CHANGED", 1, false)
		assert.is_nil(ns.marks.equip)
	end)

	it("waits while a split stack is on the cursor", function()
		M.cursorItem = true
		setCount(2, 10)
		assert.is_nil(mine() and mine()["i:2318"])
		-- dropped back into another slot: the total is whole again, nothing lost
		M.bags[0][4] = { HIDE, 10 }
		M.cursorItem = false
		M.fire("CURSOR_CHANGED")
		assert.is_nil(mine() and mine()["i:2318"])
	end)

	it("starts a new baseline after a scan with a secret", function()
		_G.issecretvalue = function(v)
			return v == HIDE
		end
		drink(1, 4)
		assert.is_nil(mine())
		assert.equal(1, ns.counters.habitSecretSkips)
		_G.issecretvalue = function()
			return false
		end
		-- the loss behind the secret is not pinned on the vendor that opens next
		M.fire("MERCHANT_SHOW")
		M.fire("BAG_UPDATE_DELAYED")
		assert.is_nil(mine())
		setCount(1, 3)
		assert.equal(1, mine()["i:118"].n.vendor)
	end)

	it("reports habits in the selftest", function()
		drink(1, 4)
		local st = ns.selftest.snapshot("test")
		assert.equal(1, st.habits.items)
		assert.equal(0, st.habits.habits)
		assert.is_true(st.habits.baseline)
		assert.equal("use", st.habits.last.action)
	end)
end)
