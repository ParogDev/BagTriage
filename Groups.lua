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
	-- the TSM custom price source that decides Post (value >= 1 copper) against Sell
	postSource = "post",
}
