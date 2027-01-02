-- The TSM group names BagTriage acts on. They mirror the plan's role table (Bank and Character); when the
-- plan renames a group, change it here and nowhere else. Paths use TSM's backtick separator.
local _, ns = ...

ns.Groups = {
	-- never posted, never moved: the badge says Keep on every character
	keep = "Keep (never post)",
	-- the parent of one subgroup per profession: Materials`<Profession>
	materials = "Materials",
	-- profession names as GetProfessionInfo returns them on an enUS client, and as the subgroups are named
	professions = {
		"Alchemy",
		"Blacksmithing",
		"Cooking",
		"Enchanting",
		"Engineering",
		"First Aid",
		"Fishing",
		"Herbalism",
		"Jewelcrafting",
		"Leatherworking",
		"Mining",
		"Skinning",
		"Tailoring",
	},
	-- stay with whoever holds them: no mail, no post (thread and dyes bought from vendors)
	stay = { "Materials`Vendor-bought" },
	-- never banked, even by a character with the profession: worth posting goes to the Bank, the rest is
	-- sold. Exceptions under a profession group, and professions no character holds.
	toBank = {
		"Materials`Leatherworking`Outgrown tiers",
		"Materials`Leatherworking`Pristine Scale",
		"Materials`Cooking",
	},
	-- profession materials a character with the profession sells instead of banking, unless it is that
	-- profession's crafter (/bagtriage crafter)
	sellOwn = {
		"Materials`Tailoring",
		"Materials`Blacksmithing",
		"Materials`Mining",
		"Materials`Enchanting",
	},
	-- the TSM custom price source that decides Post (value >= 1 copper) against Sell
	postSource = "post",
	-- the TSM custom price source by which disenchanting beats both vendor and AH (>= 1 copper: disenchant)
	deSource = "dewins",
	-- the same against the vendor alone, for soulbound items: they can't be auctioned
	deBoundSource = "debound",
	-- what the tooltip lists while Alt is held: dust and auction after the 5% cut, and the vendor
	dustSource = "0.95 * destroy",
	auctionSource = "ahnet",
	vendorSource = "vendorsell",
	-- a TSM group whose items always go to the enchanter, when the plan has one
	toEnchanter = "To the enchanter",
	-- the profession that disenchants
	enchanting = "Enchanting",
}
