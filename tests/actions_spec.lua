-- The Sell and Disenchant buttons, and the worth line: they follow the badges, soulbound copies included.
local mock = require("tests.wow_mock")

describe("actions", function()
	local M, ns

	before_each(function()
		M = mock.install()
		M.professions = { "Enchanting" }
		M.groups["i:9999"] = "BoE gear"
		M.prices["i:9999"] = 5000
		M.classes[9999], M.classes[8888] = 4, 4
		M.debound["i:8888"] = 3600
		M.bags = {
			[0] = {
				[1] = { 9999, 1, quality = 2, bound = true }, -- post wins, but bound: S
				[2] = { 9999, 1, quality = 2 }, -- tradeable: M
				[3] = { 8888, 1, quality = 2, bound = true }, -- D
				[4] = { 1234, 1, quality = 0, noValue = true }, -- grey, worth nothing
				[5] = { 7777, 1, quality = 2, bound = true }, -- in no group: ?
			},
		}
		ns = M.loadAddon(".", nil)
	end)

	local function slots(list)
		local out = {}
		for _, e in ipairs(list) do
			out[#out + 1] = e.slot
		end
		return out
	end

	it("lists the soulbound copies under S and D, and nothing else", function()
		ns.actions.collect()
		assert.same({ 1 }, slots(ns.actions.sell))
		assert.same({ 3 }, slots(ns.actions.disenchant))
	end)

	it("sells and disenchants no piece of an equipment set, read afresh before each click", function()
		M.merchant = true
		M.classes[7777] = 4
		ns.actions.collect()
		assert.same({ 1, 5 }, slots(ns.actions.sell)) -- soulbound gear in no group is sold on price
		-- saved a moment ago, before any event reached the addon
		M.sets = { [0] = { [5] = 9999, [7] = 8888 }, [1] = { [5] = 7777 } }
		assert.equal(0, ns.actions.sellAll())
		ns.actions.collect()
		assert.same({}, ns.actions.disenchant)
	end)

	it("acts on no gear while the client won't list a set", function()
		M.merchant = true
		M.sets = { [0] = { [5] = 1 } }
		_G.C_EquipmentSet.GetItemIDs = function()
			return nil
		end
		assert.equal(0, ns.actions.sellAll())
		assert.same({}, ns.actions.disenchant)
	end)

	it("sells only at a merchant", function()
		assert.equal(0, ns.actions.sellAll())
		assert.same({}, M.used)
		M.merchant = true
		assert.equal(1, ns.actions.sellAll())
		assert.same({ { 0, 1 } }, M.used)
	end)

	it("sells at most 12 a click, and never a flagged item", function()
		M.merchant = true
		for slot = 1, 15 do
			M.bags[0][slot] = { 9999, 1, quality = 2, bound = true }
		end
		assert.equal(12, ns.actions.sellAll())
		BagTriageDB.flags["i:9999"] = { want = "Keep (never post)", from = "BoE gear", role = "character", at = 1 }
		assert.equal(0, ns.actions.sellAll())
	end)

	it("never disenchants a flagged item", function()
		BagTriageDB.flags["i:8888"] = { want = "Keep (never post)", from = "", role = "character", at = 1 }
		ns.actions.collect()
		assert.same({}, ns.actions.disenchant)
	end)

	it("acts on nothing while TSM doesn't know the post source", function()
		M.merchant, M.postBroken = true, true
		assert.equal(0, ns.actions.sellAll())
		assert.truthy(ns.actions.state:find("post price source", 1, true))
	end)

	it("prices two suffixes of one item apart", function()
		M.merchant = true
		M.prices["i:9999::1"], M.prices["i:9999::2"] = nil, 5000
		M.bags[0] = {
			[1] = { 9999, 1, quality = 2, link = "i:9999::1" },
			[2] = { 9999, 1, quality = 2, link = "i:9999::2" },
		}
		ns.actions.collect()
		assert.same({ 1 }, slots(ns.actions.sell))
	end)

	it("aims the secure button at the D item, and at nothing once it is skipped", function()
		local attrs = {}
		local button = {
			SetAttribute = function(_, k, v)
				attrs[k] = v
			end,
		}
		ns.actions.prepare(button)
		assert.equal("spell", attrs.type1)
		assert.equal(0, attrs["target-bag1"])
		assert.equal(3, attrs["target-slot1"])
		assert.is_nil(attrs["target-slot"]) -- would serve the right button too
		ns.actions.skip()
		ns.actions.prepare(button)
		assert.is_nil(attrs.type1)
		assert.is_nil(attrs["target-slot1"])
		M.combat, attrs = true, {}
		ns.actions.prepare(button)
		assert.same({}, attrs)
	end)

	it("never lists an auction price for a soulbound copy", function()
		M.sources = {
			["0.95 * destroy"] = { ["i:9999"] = 112 },
			vendorsell = { ["i:9999"] = 41 },
			ahnet = { ["i:9999"] = 184 },
		}
		assert.equal("Worth: disenchant 112c, vendor 41c (soulbound: no auction)", ns.worthText(9999, true))
		assert.equal("Worth: disenchant 112c, vendor 41c, auction 184c", ns.worthText(9999, false))
		assert.is_nil(ns.worthText(1, false))
	end)

	describe("an item TSM doesn't know yet", function()
		-- the copy's quality, then the base item's level
		for _, late in ipairs({ "i:8888::1", "i:8888" }) do
			it("is not asked for a disenchant value before its data arrives: " .. late, function()
				local link = "i:8888::1"
				M.debound[link] = 3600
				M.sources = { ["0.95 * destroy"] = { [link] = 3600 } }
				M.bags[0] = { [3] = { 8888, 1, quality = 2, bound = true, link = link } }
				M.unknown[late] = true
				ns.actions.collect()
				ns.worthText(8888, true, link)
				assert.same({}, M.poisoned)
				assert.same({}, ns.actions.disenchant)
				assert.equal(1, #M.timers)

				M.unknown = {}
				M.timers[1]()
				ns.actions.collect()
				assert.same({ 3 }, slots(ns.actions.disenchant))
				assert.equal("Worth: disenchant 3600c (soulbound: no auction)", ns.worthText(8888, true, link))
			end)
		end

		it("has TSM fetch its data, copy and base item, while it is still in the loot window", function()
			local instant = _G.C_Item.GetItemInfoInstant
			_G.C_Item.GetItemInfoInstant = function(item)
				return instant(tonumber(item) or tonumber(item:match("^i:(%d+)")))
			end
			M.loot = { false, "i:8888::1", "i:2318" }
			M.unknown["i:8888::1"], M.unknown["i:8888"] = true, true
			ns.warmLoot()
			assert.same({ "itemlevel i:8888", "itemquality i:8888::1" }, M.asked)
			assert.same({}, M.poisoned)
		end)

		it("is looked at again only a few times when the data never comes", function()
			M.bags[0] = { [3] = { 8888, 1, quality = 2, bound = true } }
			M.unknown["i:8888"] = true
			for i = 1, 20 do
				ns.actions.collect()
				if M.timers[i] then
					M.timers[i]()
				end
			end
			assert.equal(10, #M.timers)
		end)
	end)
end)
