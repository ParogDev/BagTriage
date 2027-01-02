-- The action table and the flag bookkeeping, without a client.
local ns = {}
assert(loadfile("Groups.lua"))("BagTriage", ns)
assert(loadfile("Logic.lua"))("BagTriage", ns)
local L, G = ns.Logic, ns.Groups

local function decide(t)
	t.groups = G
	t.quality = t.quality or 1
	return L.decide(t)
end

describe("decide", function()
	it("keeps the Keep group on every role, grey or not", function()
		for _, role in ipairs({ "bank", "character" }) do
			assert.equal("keep", decide({ path = "Keep (never post)", role = role }).kind)
			assert.equal("keep", decide({ path = "Keep (never post)`Sub", role = role, quality = 0 }).kind)
		end
	end)

	it("sells grey items, grouped or not", function()
		assert.equal("sell", decide({ path = nil, role = "character", quality = 0 }).kind)
		assert.equal("sell", decide({ path = "Materials`Leatherworking", role = "bank", quality = 0 }).kind)
	end)

	it("judges gear and recipes in no group by price, and leaves the rest alone", function()
		local function loose(t)
			t.role = t.role or "character"
			if t.vendor == nil then
				t.vendor = true
			end
			return decide(t).kind
		end
		assert.equal("sell", loose({ class = 4, quality = 2, bound = true, postValue = 500 }))
		assert.equal("sell", loose({ class = 2, quality = 2 }))
		assert.equal("mail", loose({ class = 4, quality = 2, postValue = 500 }))
		assert.equal("post", loose({ class = 9, postValue = 500, role = "bank" }))
		assert.equal("sell", loose({ class = 9, bound = true }))
		assert.equal("disenchant", loose({ class = 4, quality = 3, bound = true, deGain = 9, isEnchanter = true }))
		assert.equal("keep", loose({ class = 4, quality = 2, bound = true, vendor = false }))
		assert.equal("keep", loose({ class = 2, quality = 1 })) -- a skinning knife
		assert.equal("keep", loose({ class = 7 })) -- an enchanting rod
		assert.equal("keep", loose({ class = 12 })) -- a quest item
		assert.equal("keep", loose({})) -- class not known yet
	end)

	it("never touches set or worn gear, whatever it is worth", function()
		for _, path in ipairs({ "BoE gear", "To the enchanter", false }) do
			for _, bound in ipairs({ true, false }) do
				local a = decide({
					path = path or nil,
					class = 4,
					quality = 3,
					vendor = true,
					role = "character",
					bound = bound,
					inUse = true,
					postValue = 500,
					deGain = 500,
					isEnchanter = true,
				})
				assert.equal("keep", a.kind)
			end
		end
	end)

	it("posts or sells profession materials on the bank by the post price", function()
		local a = decide({ path = "Materials`Leatherworking", role = "bank", postValue = 10 })
		assert.equal("post", a.kind)
		assert.equal("Leatherworking", a.profession)
		assert.equal("sell", decide({ path = "Materials`Leatherworking", role = "bank", postValue = 0 }).kind)
	end)

	it("banks profession materials on a character with the profession", function()
		local a = decide({ path = "Materials`Leatherworking", role = "character", has = { Leatherworking = true } })
		assert.equal("bank", a.kind)
	end)

	it("counts subgroups of a profession group as that profession", function()
		local a =
			decide({ path = "Materials`Leatherworking`Hides", role = "character", has = { Leatherworking = true } })
		assert.equal("bank", a.kind)
	end)

	it("mails profession materials worth posting to the bank, never to an alt, and sells the rest", function()
		local a = decide({ path = "Materials`Tailoring", role = "character", has = {}, postValue = 10 })
		assert.equal("mail", a.kind)
		assert.equal("Bank", a.to)
		assert.equal("Mail -> Bank", L.describe(a))
		assert.equal("sell", decide({ path = "Materials`Tailoring", role = "character", has = {} }).kind)
	end)

	it("disenchants on the enchanter when that wins, grouped or not", function()
		for _, path in ipairs({ "BoE gear", false }) do
			local a = decide({
				path = path or nil,
				class = 4,
				quality = 2,
				role = "character",
				deGain = 66,
				isEnchanter = true,
			})
			assert.equal("Disenchant", L.describe(a))
			assert.equal("D", L.KINDS[a.kind].badge)
		end
		local close = { class = 4, quality = 2, vendor = true, role = "character", deGain = 0.5, isEnchanter = true }
		assert.equal("sell", decide(close).kind)
	end)

	it("changes nothing off the enchanter when disenchanting wins", function()
		local function off(t)
			t.deGain, t.enchanter = 66, "Ada Dust"
			return decide(t).kind
		end
		assert.equal("mail", off({ path = "BoE gear", role = "character", postValue = 500 }))
		assert.equal("sell", off({ path = "BoE gear", role = "character" }))
		assert.equal("post", off({ path = "BoE gear", role = "bank", postValue = 5 }))
		assert.equal("sell", off({ class = 4, quality = 2, vendor = true, role = "character" }))
	end)

	it("routes the enchanter group to the enchanter whatever dewins says", function()
		local a = decide({ path = "To the enchanter", role = "bank", enchanter = "E" })
		assert.equal("disenchant", a.kind)
		assert.equal("E", a.to)
	end)

	it("never disenchants Keep or profession materials", function()
		assert.equal("keep", decide({ path = "Keep (never post)", role = "bank", deGain = 99 }).kind)
		local lw = { Leatherworking = true }
		local m = decide({ path = "Materials`Leatherworking", role = "character", has = lw, deGain = 99 })
		assert.equal("bank", m.kind)
	end)

	it("sells the sellOwn professions' materials even on a character with the profession", function()
		for _, prof in ipairs({ "Tailoring", "Blacksmithing", "Mining", "Enchanting" }) do
			local path, has = "Materials`" .. prof, { [prof] = true }
			local a = decide({ path = path, role = "character", has = has, postValue = 10 })
			assert.equal("mail", a.kind)
			assert.equal("Bank", a.to)
			assert.equal("sell", decide({ path = path, role = "character", has = has }).kind)
		end
	end)

	it("joins a Forever surname and parses crafter names with spaces", function()
		assert.equal("Ada Vault", L.fullName("Ada", "Vault", " "))
		assert.equal("Solo", L.fullName("Solo", nil, " "))
		assert.equal("Solo", L.fullName("Solo", "", " "))
		assert.same({ "Enchanting", "Ada Dust" }, { L.parseCrafter(G, "enchanting Ada Dust") })
		assert.same({ "First Aid", "Medic" }, { L.parseCrafter(G, " First Aid  Medic ") })
		assert.same({}, { L.parseCrafter(G, "tailoring") })
		assert.same({}, { L.parseCrafter(G, "Dancing Bob") })
		assert.is_true(L.sameName("Ada Dust", "ada dust-PvP"))
	end)

	it("treats a Materials subgroup that is no profession as any other group", function()
		assert.equal("sell", decide({ path = "Materials`Cloth", role = "bank" }).kind)
		assert.equal("post", decide({ path = "Materials`Cloth", role = "bank", postValue = 5 }).kind)
	end)

	it("posts or sells other groups on the bank by the post price", function()
		assert.equal("post", decide({ path = "BoE gear", role = "bank", postValue = 1 }).kind)
		assert.equal("sell", decide({ path = "BoE gear", role = "bank", postValue = 0 }).kind)
		assert.equal("sell", decide({ path = "BoE gear", role = "bank", postValue = nil }).kind)
	end)

	it("mails other groups with a post price to the bank from a character, sells the rest", function()
		local a = decide({ path = "BoE gear", role = "character", postValue = 120 })
		assert.equal("mail", a.kind)
		assert.equal("Bank", a.to)
		assert.equal("sell", decide({ path = "BoE gear", role = "character", postValue = 0.5 }).kind)
	end)

	it("never mails or posts a soulbound item", function()
		for _, role in ipairs({ "bank", "character" }) do
			assert.equal("sell", decide({ path = "BoE gear", role = role, postValue = 120, bound = true }).kind)
		end
	end)

	it("keeps gear in use whatever its price, group or quality", function()
		local gear = { role = "character", inUse = true, isEnchanter = true, deGain = 50, postValue = 120 }
		assert.equal("keep", decide(gear).kind)
		gear.path = "BoE gear"
		assert.equal("keep", decide(gear).kind)
		gear.quality = 0
		assert.equal("keep", decide(gear).kind)
	end)
end)

describe("decide for the batch 15 exceptions", function()
	it("keeps vendor-bought materials where they are", function()
		for _, role in ipairs({ "bank", "character" }) do
			assert.equal("keep", decide({ path = "Materials`Vendor-bought", role = role, postValue = 100 }).kind)
		end
	end)

	it("never banks the exceptions under Leatherworking, even on a leatherworker", function()
		for _, p in ipairs({ "Materials`Leatherworking`Outgrown tiers", "Materials`Leatherworking`Pristine Scale" }) do
			local a = decide({ path = p, role = "character", has = { Leatherworking = true }, postValue = 10 })
			assert.equal("mail", a.kind)
			assert.equal("Bank", a.to)
			local b = decide({ path = p, role = "character", has = { Leatherworking = true }, postValue = 0 })
			assert.equal("sell", b.kind)
			assert.equal("post", decide({ path = p, role = "bank", postValue = 10 }).kind)
			assert.equal("sell", decide({ path = p, role = "bank", postValue = 0 }).kind)
		end
	end)

	it("mails Cooking materials to the bank even from a cook", function()
		local a = decide({ path = "Materials`Cooking", role = "character", has = { Cooking = true }, postValue = 5 })
		assert.equal("mail", a.kind)
		assert.equal("Bank", a.to)
	end)

	it("still banks the rest of Leatherworking for a leatherworker", function()
		local a = decide({ path = "Materials`Leatherworking", role = "character", has = { Leatherworking = true } })
		assert.equal("bank", a.kind)
	end)
end)

describe("decide with a crafter", function()
	local crafters = { Tailoring = "Stitch" }
	local function crafter(prof)
		return L.crafterFor(crafters, prof)
	end

	it("banks the profession's reagents on the crafter", function()
		local a = decide({ path = "Materials`Tailoring", role = "character", me = "stitch", crafter = crafter })
		assert.equal("bank", a.kind)
	end)

	it("mails them to the crafter from every other character, with the profession or without", function()
		for _, t in ipairs({
			{ role = "character", has = { Tailoring = true } },
			{ role = "character", has = {} },
			{ role = "bank" },
		}) do
			t.path, t.me, t.crafter = "Materials`Tailoring`Bolts", "Other", crafter
			local a = decide(t)
			assert.equal("mail", a.kind)
			assert.equal("Stitch", a.to)
		end
	end)

	it("leaves the role table alone for professions without a crafter", function()
		local a = decide({
			path = "Materials`Leatherworking",
			role = "character",
			me = "Other",
			has = { Leatherworking = true },
			crafter = crafter,
		})
		assert.equal("bank", a.kind)
		local b = decide({ path = "Materials`Leatherworking", role = "bank", crafter = crafter, postValue = 5 })
		assert.equal("post", b.kind)
	end)

	it("treats an empty crafter as none", function()
		assert.is_nil(L.crafterFor({ Tailoring = "" }, "Tailoring"))
		assert.is_nil(L.crafterFor(nil, "Tailoring"))
	end)

	it("matches names without case or realm", function()
		assert.is_true(L.sameName("Stitch-Some Realm", "stitch"))
		assert.is_false(L.sameName("Stitcher", "Stitch"))
	end)
end)

describe("professionOf", function()
	it("needs Materials and a listed profession", function()
		assert.equal("Mining", L.professionOf("Materials`Mining", G))
		assert.is_nil(L.professionOf("Materials", G))
		assert.is_nil(L.professionOf("Crafted`Mining", G))
		assert.is_nil(L.professionOf("Materials`Other mats", G))
		assert.is_nil(L.professionOf(nil, G))
	end)
end)

describe("flags", function()
	it("stores the exact shape flags.py reads", function()
		local flags = {}
		L.setFlag(flags, 2318, "Materials`Leatherworking", "BoE gear", "character", 123)
		assert.same(
			{ want = "Materials`Leatherworking", from = "BoE gear", role = "character", at = 123 },
			flags["i:2318"]
		)
		L.setFlag(flags, 5, "Materials", nil, "bank", 1)
		assert.equal("", flags["i:5"].from)
	end)

	it("clears a flag once the item's group is the wanted one", function()
		local flags = {}
		L.setFlag(flags, 2318, "Materials`Leatherworking", "BoE gear", "character", 1)
		local f, cleared = L.reconcile(flags, 2318, "BoE gear")
		assert.is_not_nil(f)
		assert.is_false(cleared)
		f, cleared = L.reconcile(flags, 2318, nil)
		assert.is_not_nil(f)
		assert.is_false(cleared)
		f, cleared = L.reconcile(flags, 2318, "Materials`Leatherworking")
		assert.is_nil(f)
		assert.is_true(cleared)
		assert.is_nil(flags["i:2318"])
	end)

	it("clears by hand", function()
		local flags = {}
		L.setFlag(flags, 1, "A", "", "bank", 1)
		assert.is_true(L.clearFlag(flags, 1))
		assert.is_false(L.clearFlag(flags, 1))
	end)
end)

describe("holder", function()
	it("finds another character with the profession, never a bank or self", function()
		local chars = {
			["Bankie-Realm"] = { role = "bank", professions = { "Tailoring" } },
			["Me-Realm"] = { role = "character", professions = { "Tailoring" } },
			["Tailor-Realm"] = { role = "character", professions = { "Tailoring", "Enchanting" } },
		}
		assert.equal("Tailor", L.holder(chars, "Me-Realm", "Tailoring"))
		assert.is_nil(L.holder(chars, "Me-Realm", "Mining"))
	end)
end)

describe("tree", function()
	it("nests paths by segment, sorted", function()
		local root = L.tree({ "Materials`Mining", "BoE gear", "Materials", "Materials`Leatherworking" })
		assert.equal("BoE gear", root.children[1].name)
		local mats = root.children[2]
		assert.equal("Materials", mats.path)
		assert.equal("Materials`Leatherworking", mats.children[1].path)
		assert.equal("Materials`Mining", mats.children[2].path)
	end)

	describe("notes", function()
		it("strips chat markup down to readable text", function()
			assert.equal("[Light Leather] x", L.plainText("|cff1eff00|Hitem:2318::::|h[Light Leather]|h|r x"))
			assert.equal("[Copper Ore]", L.plainText("|cnIQ1:|Hitem:2770|h[Copper Ore]|h|r"))
			assert.equal("a  b", L.plainText(" a |A:atlas:12:12|a b "))
		end)

		it("finds the item a typed note links", function()
			assert.equal(2318, L.noteItemID("|cff1eff00|Hitem:2318::::|h[Light Leather]|h|r x"))
			assert.is_nil(L.noteItemID("no link here"))
		end)

		it("appends, refuses empty text, caps the length on a whole character", function()
			local notes = {}
			assert.is_nil(L.addNote(notes, "   ", nil, "A", 1))
			assert.is_nil(L.addNote(notes, nil, nil, "A", 1))
			local n = L.addNote(notes, "hi", { id = 7 }, "A", 2)
			assert.same({ text = "hi", char = "A", at = 2, item = { id = 7 } }, n)
			local long = L.addNote(notes, ("a"):rep(254) .. "\228\184\173", nil, "A", 3)
			assert.equal(("a"):rep(254), long.text)
			assert.equal(2, #notes)
		end)

		it("lists the notes about one item", function()
			local notes = {}
			L.addNote(notes, "one", { id = 7 }, "A", 1)
			L.addNote(notes, "general", nil, "A", 2)
			L.addNote(notes, "two", { id = 7 }, "A", 3)
			local mine = L.notesFor(notes, 7)
			assert.equal(2, #mine)
			assert.equal("two", mine[2].text)
		end)
	end)
end)
