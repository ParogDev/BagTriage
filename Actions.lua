-- The buttons behind the S and D badges, in a small bar above Baganator's backpack. TSM prices an item by its
-- ID and can't see that a copy is soulbound, so its Sell Groups and Destroying windows leave those copies out.
-- Sell: shown at a merchant. Disenchant: shown while something wears a D; one click, one cast, one item.
-- The Disenchant button is secure, which makes the bar protected: it is parented to UIParent, never anchored to
-- Baganator's frame (that frame must open in combat), and never touched in combat.
local _, ns = ...

local L = ns.Logic

local DISENCHANT_SPELL = 13262
-- the merchant's buyback holds 12: a click never sells more than can be bought back
local SELL_MAX = 12
local POLL_SECONDS = 0.25

local A = { dirty = true, skipped = {}, sell = {}, disenchant = {}, sold = 0, clicks = 0 }
ns.actions = A

local function isSecret(v)
	return issecretvalue ~= nil and issecretvalue(v)
end

local function lastBag()
	local c = Constants and Constants.InventoryConstants
	return (c and tonumber(c.NumBagSlots) or 4) + (c and tonumber(c.NumReagentBagSlots) or 0)
end

local function addSlot(bag, slot, info)
	local action, _, flag = ns.evaluate(info.itemID, info.hyperlink, info.quality, info.isBound)
	if not action or info.isLocked or flag or select(3, ns.habitOf(info.itemID, action)) then
		return
	end
	local entry = { bag = bag, slot = slot, id = info.itemID, link = info.hyperlink }
	if action.kind == "sell" and not info.hasNoValue then
		A.sell[#A.sell + 1] = entry
	elseif action.kind == "disenchant" and not action.to and not A.skipped[info.itemID] then
		A.disenchant[#A.disenchant + 1] = entry
	end
end

-- Fills A.sell and A.disenchant from the bags, by the same verdict as the badges. Left out of both: flagged
-- items and items whose habit disagrees with TSM. Left out of the sale: items a vendor doesn't buy.
function A.collect()
	A.sell, A.disenchant, A.state = {}, {}, "ok"
	if not ns.db or not ns.tsmReady() then
		A.state = "TSM_API absent"
		return
	end
	if not ns.postSourceValid() then
		-- without it every item reads "no post price", and valuable ones would go to the vendor
		A.state = "TSM's post price source is missing or broken"
		return
	end
	ns.forgetSets()
	for bag = 0, lastBag() do
		local slots = C_Container.GetContainerNumSlots(bag)
		for slot = 1, not isSecret(slots) and tonumber(slots) or 0 do
			local info = C_Container.GetContainerItemInfo(bag, slot)
			if info then
				if isSecret(info.itemID) or isSecret(info.isBound) or isSecret(info.quality) then
					A.sell, A.disenchant, A.state = {}, {}, "bag contents are secret right now"
					return
				end
				addSlot(bag, slot, info)
			end
		end
	end
end

-- Asked of the client, not remembered from events: away from a merchant, using an item would equip or eat it.
function A.atMerchant()
	return C_PlayerInteractionManager.IsInteractingWithNpcOfType(Enum.PlayerInteractionType.Merchant) == true
end

function A.sellAll()
	if not A.atMerchant() then
		return 0
	end
	A.collect()
	local n = math.min(#A.sell, SELL_MAX)
	for i = 1, n do
		C_Container.UseContainerItem(A.sell[i].bag, A.sell[i].slot)
	end
	A.sold = A.sold + n
	A.dirty = true
	return n
end

-- Points the secure button at the first D item. The template uses the item only when the spell is waiting for a
-- target, so a cast that fails never equips it. Every attribute is for the left button (suffix 1): a right-click
-- must not hand the slot to some other spell that waits for an item.
function A.prepare(button)
	if InCombatLockdown() then
		return
	end
	A.collect()
	local e = A.disenchant[1]
	button:SetAttribute("type1", e and "spell" or nil)
	button:SetAttribute("spell1", DISENCHANT_SPELL)
	button:SetAttribute("target-bag1", e and e.bag)
	button:SetAttribute("target-slot1", e and e.slot)
end

function A.skip()
	local e = A.disenchant[1]
	if e then
		A.skipped[e.id] = true
		A.dirty = true
	end
end

-- Baganator's visible backpack: it builds one frame per view (category or single) and skin.
function A.backpack()
	local skins = Baganator and Baganator.API and Baganator.API.Skins
	local skin = skins and skins.GetCurrentSkin and skins.GetCurrentSkin() or ""
	for _, view in ipairs({ "CategoryView", "SingleView" }) do
		local f = _G["Baganator_" .. view .. "BackpackViewFrame" .. skin]
		if f and f:IsVisible() then
			return f
		end
	end
	return nil
end

local function showList(button, title, list, hint)
	GameTooltip:SetOwner(button, "ANCHOR_TOPLEFT")
	GameTooltip:SetText(title)
	for i = 1, math.min(#list, SELL_MAX) do
		GameTooltip:AddLine(list[i].link or ("item " .. list[i].id))
	end
	if #list > SELL_MAX then
		GameTooltip:AddLine(("and %d more"):format(#list - SELL_MAX))
	end
	GameTooltip:AddLine(hint, 0.8, 0.8, 0.65, true)
	if #C_EquipmentSet.GetEquipmentSetIDs() == 0 then
		GameTooltip:AddLine("You have no equipment sets: only worn gear is protected.", 1, 0.3, 0.3, true)
	end
	GameTooltip:Show()
end

local function hideList()
	GameTooltip:Hide()
end

function A.build()
	local bar = CreateFrame("Frame", "BagTriageActions", UIParent)
	bar:SetSize(1, 22)
	bar:SetFrameStrata("HIGH")
	bar:SetClampedToScreen(true)
	bar:Hide()

	local sell = CreateFrame("Button", nil, bar, "UIPanelButtonTemplate")
	sell:SetSize(90, 22)
	sell:SetScript("OnClick", function()
		A.sellAll()
	end)
	sell:SetScript("OnEnter", function(self)
		showList(self, "Sell to this vendor", A.sell, "Badged S, soulbound too. 12 a click: you can buy them all back.")
	end)
	sell:SetScript("OnLeave", hideList)

	local de = CreateFrame("Button", "BagTriageDisenchant", bar, "UIPanelButtonTemplate, SecureActionButtonTemplate")
	de:SetSize(110, 22)
	de:SetPoint("RIGHT", bar, "RIGHT")
	de:RegisterForClicks("AnyUp", "AnyDown")
	de:SetScript("PreClick", function(self, button)
		if button == "LeftButton" then
			A.prepare(self)
		end
	end)
	de:SetScript("PostClick", function(_, button, down)
		if button == "RightButton" and not down then
			A.skip()
		elseif button == "LeftButton" and not down then
			A.clicks = A.clicks + 1
		end
	end)
	de:SetScript("OnEnter", function(self)
		showList(self, "Disenchant", A.disenchant, "Click: disenchant the first. Right-click: skip it until /reload.")
	end)
	de:SetScript("OnLeave", hideList)
	A.bar, A.sellButton, A.deButton = bar, sell, de
end

-- Shows, fills and places the bar, out of combat only.
function A.update()
	if InCombatLockdown() or not A.bar then
		return
	end
	local bag = A.backpack()
	if not bag then
		A.bar:Hide()
		A.dirty = true
		return
	end
	if A.dirty then
		A.dirty = false
		A.collect()
	end
	local canSell = #A.sell > 0 and A.atMerchant()
	local canDE = #A.disenchant > 0 and C_SpellBook.IsSpellKnown(DISENCHANT_SPELL)
	if not (canSell or canDE) then
		A.bar:Hide()
		return
	end
	A.sellButton:SetShown(canSell)
	A.sellButton:SetText(("Sell S (%d)"):format(#A.sell))
	A.deButton:SetShown(canDE)
	A.deButton:SetText(("Disenchant (%d)"):format(#A.disenchant))
	A.sellButton:ClearAllPoints()
	A.sellButton:SetPoint("RIGHT", A.bar, "RIGHT", canDE and -114 or 0, 0)
	A.bar:SetWidth((canSell and 90 or 0) + (canDE and 110 or 0) + (canSell and canDE and 4 or 0))
	local right, top = bag:GetRight(), bag:GetTop()
	if right and top then
		local scale = bag:GetEffectiveScale() / UIParent:GetEffectiveScale()
		A.bar:ClearAllPoints()
		A.bar:SetPoint("BOTTOMRIGHT", UIParent, "BOTTOMLEFT", right * scale, top * scale + 2)
	end
	A.bar:Show()
end

-- For the selftest.
function A.status()
	return {
		built = A.bar ~= nil,
		backpack = A.seenBackpack == true,
		state = A.state,
		sell = #A.sell,
		disenchant = #A.disenchant,
		skipped = L.count(A.skipped),
		sold = A.sold,
		clicks = A.clicks,
		spellKnown = C_SpellBook.IsSpellKnown(DISENCHANT_SPELL) == true,
		error = A.error,
	}
end

local function run(fn)
	local ok, err = pcall(fn)
	if not ok then
		A.error = tostring(err)
	end
end

local frame = CreateFrame("Frame")
frame:RegisterEvent("PLAYER_LOGIN")
frame:RegisterEvent("BAG_UPDATE_DELAYED")
frame:RegisterEvent("PLAYER_REGEN_DISABLED")
frame:SetScript("OnEvent", function(_, event)
	if event == "PLAYER_LOGIN" then
		if InCombatLockdown() then
			A.error = "logged in during combat: no buttons until the next reload"
			return
		end
		run(A.build)
		C_Timer.NewTicker(POLL_SECONDS, function()
			run(A.update)
			A.seenBackpack = A.seenBackpack or A.backpack() ~= nil
		end)
	elseif event == "BAG_UPDATE_DELAYED" then
		A.dirty = true
	elseif event == "PLAYER_REGEN_DISABLED" and A.bar then
		-- fires just before the lockdown, so the protected bar can still be hidden
		A.bar:Hide()
	end
end)
