# BagTriage

A WoW: Forever addon for [Baganator](https://github.com/plusmouse/Baganator) and TradeSkillMaster. Each bag and bank item gets a corner badge that says what TSM does with it on the character you are playing:

| Badge | Meaning |
|---|---|
| K | Keep: the item is in `Keep (never post)`, or it is gear you wear or have in an equipment set |
| B | Bank: a material for a profession this character has |
| M | Mail: worth posting, so it goes to the Bank character (or to the profession's crafter, if you set one) |
| P | Post: the Bank character posts it |
| S | Sell to a vendor (grey, no `post` price, or soulbound) |
| D | Disenchant: on a character with Enchanting, a weapon or armor piece worth more disenchanted (TSM custom sources `dewins`, and `debound` for soulbound items) |

Green or better gear and recipes in no TSM group are judged by price: disenchant, auction or vendor, whichever pays most. Everything else in no group (quest items, consumables, trade goods, plain tools) shows K and is left alone.

Gear in an equipment set always shows K, so save a set for each spec you play: anything you leave out of your sets can be badged for sale or disenchanting.

The tooltip says the same in words, with the group path, or the reason when no group decided it.

If TSM has an item in the wrong group, Alt+Right-click it in the bags and choose **TSM: wrong category...**, then the group it belongs in. The item gets a red `!` and the flag is saved in `BagTriageDB.flags`. Once TSM has the item in that group, the flag clears itself. BagTriage never changes TSM.

## Buttons

TSM prices an item by its ID and can't see that your copy is soulbound, so its Sell Groups and Destroying windows leave soulbound copies out. BagTriage puts two buttons above Baganator's backpack, shown only when there is something to do and never in combat:

- **Sell S**, at a merchant: sells what is badged S, 12 items a click (the size of the buyback list). Items you flagged, and items where your habit disagrees with TSM, are left out.
- **Disenchant**, on a character who knows the spell: disenchants the first item badged D. One click is one cast. Right-click skips that item until the next reload, for instance when your skill is too low for it.

Point at a button to see what it would act on. The tooltip's Worth line says what an item brings disenchanted, at the vendor and at auction (after the 5% cut). A soulbound copy never lists an auction price.

## Notes

To write something down for later (a wrong badge, a group that should change, an idea), Alt+Right-click the item and choose **Add a note for Claude...**, or type `/bagtriage note <text>`. Shift-click an item into that line to tie the note to it. A note saves the item's name, TSM group and badge with your text in `BagTriageDB.notes`, so it still makes sense when you read it outside the game. The file is written at the next `/reload` or logout. The item's tooltip shows its latest note. `/bagtriage notes` lists them all, and `/bagtriage notes clear` empties the list once you've dealt with them.

## Habits

BagTriage watches what you do with your items on each character and counts it: banked, mailed (and to whom), used, vendored, posted, crafted with, destroyed, disenchanted. A loss from your bags is named by what was open at the time (bank, vendor, auction house, trade, a profession window) or what just happened (a delete, a disenchant, a quest turn-in, equipping it). With nothing open, it counts as used only right after you cast something (drinking, eating, bandaging, applying a poison); a loss nothing explains is not counted. Mail counts once the send succeeds. In instances, where the client hides item details, counting starts over once they are readable again.

Doing the same thing three times makes a habit. When your habit disagrees with what TSM does with the item, it gets a small yellow dot in the bottom-left corner, and the tooltip says so (the counts show only then):

```
You: used 4, banked 1
Your habit: Keep. TSM says Mail -> Bank.
```

`/bagtriage habits` lists every such item on this character. BagTriage never changes TSM. The counts are saved in `BagTriageDB.habits` at the next `/reload` or logout, for a tool outside the game to turn into TSM changes you review. If you don't see the dot, check Baganator's Customise > Icons for "BagTriage: habit differs from TSM".

## Low on bag space

With [DeleteCheapestItem Reloaded](https://www.curseforge.com/wow/addons/delete-cheapest-item-reloaded) installed, `/bagtriage slots 5` opens its list when you are down to 5 free bag slots (any number from 0 to 50) and leaves it open, so you can delete several things. If you close it, it stays closed until the bags are full, or until you had more room and run low again. The number applies to all your characters. `/bagtriage slots off` turns it off, which is the default. BagTriage itself never deletes anything.

In DeleteCheapestItem's settings, untick **Looting items** and leave **When looting with at most this many free slots** off. Either one closes the list when looting ends.

## Roles

- `/bagtriage bank`: this character posts. It has no professions.
- `/bagtriage character`: this character uses items and may have professions. This is the default.
- `/bagtriage crafter <profession> <name>` names one character as the crafter for a profession. That character banks the profession's materials, and every other character mails them to it, including the Bank character and other characters with the profession. `/bagtriage crafter <profession> none` clears it. By default no crafter is set.
- `/bagtriage flags` lists the flags. `/bagtriage` alone shows the role, the professions and the status.

The group names BagTriage acts on are in `Groups.lua`.

## Requirements

Baganator and TradeSkillMaster. Without TSM the badges stay hidden. If you don't see them, check Baganator's Customise > Icons: the widgets are called "BagTriage: TSM action" and "BagTriage: flagged".

## Licence

MIT.
