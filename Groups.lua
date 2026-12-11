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
	-- go to the Bank from every character whatever the price; on the Bank they post or sell by the post
	-- price. Exceptions under a profession group, and professions no character holds.
	toBank = {
		"Materials`Leatherworking`Outgrown tiers",
		"Materials`Leatherworking`Pristine Scale",
		"Materials`Cooking",
	},
	-- the TSM custom price source that decides Post (value >= 1 copper) against Sell
	postSource = "post",
	-- the TSM custom price source by which disenchanting beats both vendor and AH (>= 1 copper: disenchant)
	deSource = "dewins",
	-- the group TSM mails to the enchanter from everyone else (tools/tsm/disenchant.py fills it)
	toEnchanter = "To the enchanter",
	-- the profession that disenchants
	enchanting = "Enchanting",
}
