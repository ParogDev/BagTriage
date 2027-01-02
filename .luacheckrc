-- luacheck for a WoW: Forever addon. Run from this folder (tools\lua.ps1 does): the generated globals list
-- lives in the scaffolding root; standalone (CI in this repo) falls back to a short list.
std = "lua51"
max_line_length = 140
codes = true
ignore = {
	"212/self", -- unused self
	"212/_.*", -- unused args named _x
	"211/_.*", -- unused locals named _x
}

local ok, wow = pcall(dofile, "../../tools/luacheck-wow-globals.lua")
if ok and type(wow) == "table" then
	read_globals = {}
	for _, g in ipairs(wow.read_globals) do
		if g ~= "SlashCmdList" then
			read_globals[#read_globals + 1] = g
		end
	end
else
	-- CI in this repo runs standalone: every global the addon touches must be here.
	read_globals = {
		"CreateFrame", "C_AddOns", "C_Item", "GetBuildInfo", "WOW_PROJECT_ID", "issecretvalue", "date", "time",
		"GetTime", "UnitName", "GetNormalizedRealmName", "GetProfessions", "GetProfessionInfo", "InCombatLockdown",
		"IsAltKeyDown", "IsShiftKeyDown", "IsControlKeyDown", "C_Container", "CursorHasItem", "GetSendMailItem",
		"hooksecurefunc", "C_EquipmentSet", "C_SpellBook", "C_Timer", "C_PlayerInteractionManager",
		"GetNumLootItems", "GetLootSlotLink",
	}
end
-- FrameXML and other addons' globals the generated list doesn't carry (it is built from the C API lists).
for _, g in ipairs({
	"DEFAULT_CHAT_FRAME", "UIParent", "MenuUtil", "TooltipDataProcessor", "Enum", "Baganator", "TSM_API",
	"Constants", "StaticPopup_Show", "ACCEPT", "CANCEL", "ATTACHMENTS_MAX_SEND", "DCIFrame", "GameTooltip",
}) do
	read_globals[#read_globals + 1] = g
end

globals = { "BagTriage", "BagTriageDB", "SLASH_BAGTRIAGE1", "SlashCmdList", "StaticPopupDialogs" }

files["tests/"] = { std = "+busted", globals = { "BagTriage", "BagTriageDB", "_G" } }
exclude_files = { ".luacheckrc", ".release/" }
