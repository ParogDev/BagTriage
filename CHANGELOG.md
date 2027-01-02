# Changelog

## 0.7.1

- BagTriage no longer asks TSM what a freshly looted item is worth disenchanted before TSM knows the item. TSM kept that empty answer until the next reload, so its Destroying window could list gear the vendor pays more for, and the `D` badge could be missing. The badge now follows a moment after the loot.
- Opening a loot window makes TSM load the data of the weapons and armor in it, so TSM knows them by the time they reach your bags.

## 0.7.0

- Two buttons above Baganator's backpack do what the badges say, soulbound copies included: **Sell S** at a merchant (12 items a click, so everything can be bought back) and **Disenchant** on the enchanter (one click, one item; right-click skips the item until the next reload). Point at a button to see its list.
- Both buttons leave out items you flagged and items where your habit disagrees with TSM. They do nothing when TSM doesn't know the `post` price source.
- Two greens with the same name and different suffixes are priced apart.
- No more `?` badge. Green or better gear and recipes in no TSM group are judged by price like the rest: disenchant, auction or vendor. Quest items, consumables, trade goods and plain tools in no group show `K` and are left alone.
- Gear in any of your equipment sets is never sold, disenchanted or badged for mail. The buttons read the sets again before every click.
- The tooltip says what an item is worth disenchanted, at the vendor and at auction. A soulbound copy never lists an auction price. The `You: ...` counts show only when they disagree with the badge.
- New file `Actions.lua`: restart the game client after updating.

## 0.6.0

- `/bagtriage slots 5` opens DeleteCheapestItem's list when you are down to 5 free bag slots, and leaves it open until you close it. Off by default. If you close it, it comes back when the bags are full, or the next time they run low.

## 0.5.4

- The tooltip line gives the reason instead of `(no group)`: `Keep (worn or in an equipment set)`, `Disenchant (worth more disenchanted)`, `No TSM group (soulbound: can't be mailed or auctioned)`.
- The self-test reports the right version again; it had said 0.4.0 since then.

## 0.5.3

- Gear in one of your equipment sets, or that you are wearing, shows `K`. It could show `M`, `S` or `D` before.
- A soulbound item no longer shows `M` or `P`, because it can't be mailed or auctioned: it shows `S`, or `D` on the enchanter when disenchanting pays more.

## 0.5.2

- The enchanter gets the `D` badge again for weapons and armor worth more disenchanted, now also for items in no TSM group (quest rewards, dungeon drops), which showed `?`.
- Soulbound items are compared with the vendor price only (TSM source `debound`), because they can't be auctioned. Gear you are wearing never gets `D`.
- Only the enchanter sees it: other characters mail or sell the item as before. Items in a `To the enchanter` group still go to the enchanter.

## 0.5.1

- Tailoring, Blacksmithing, Mining and Enchanting materials are no longer banked by a character with the profession: worth posting goes to the Bank, the rest is sold. Leatherworking is still banked by a leatherworker, and a crafter set with `/bagtriage crafter` still banks its materials. The list is `sellOwn` in `Groups.lua`.

## 0.5.0

- Profession materials no longer go to the character with the profession. A character without it mails them to the Bank when TSM's `post` price is set, and sells them otherwise. A character with the profession still banks its own. The Bank sells the ones not worth posting.
- `Outgrown tiers`, `Pristine Scale` and `Materials`Cooking` follow the same test on every character: before, they were mailed to the Bank whatever the price.
- A crafter set with `/bagtriage crafter` still gets that profession's materials by mail.

## 0.4.0

- Habits: BagTriage records what you actually do with each item on each character: bank it, mail it (and to whom), use it, vendor it, post it, craft with it, destroy it, disenchant it, trade it, turn it in, equip it. Saved in `BagTriageDB.habits`.
- Three or more times doing the same thing makes a habit. When the habit disagrees with what TSM does (you drink a potion TSM would mail to the bank), the item gets a small yellow dot in the bottom-left corner. The tooltip shows `You: used 4, banked 1` and `Your habit: Keep. TSM says Mail -> Bank.`
- `/bagtriage habits` lists the items where your habit and TSM disagree.
- BagTriage still never changes TSM: the scaffolding's `tools/tsm/habits.py` turns the list into a TSM change batch to review.

## 0.3.0

- Notes: Alt+Right-click an item and choose **Add a note for Claude...**, or type `/bagtriage note <text>` (Shift-click an item into the line to tie the note to it). Each note keeps the item's name, TSM group and badge as BagTriage showed them, in `BagTriageDB.notes`. The tooltip and the menu show the latest note on an item. `/bagtriage notes` lists them; `/bagtriage notes clear` empties the list once they're handled. BagTriage acts on none of them.

## 0.2.0

- Disenchant badge `D`: a weapon or armor piece whose TSM `dewins` source is at least 1c (disenchanting beats both the vendor and the auction house), or any item in the `To the enchanter` group, goes to the enchanter. The tooltip says `Disenchant: mail -> <enchanter>`, or `Disenchant` on the enchanter. The enchanter is the Enchanting crafter if one is set, else a character with Enchanting, else the Bank.
- Records what `dewins` said per item in `BagTriageDB.disenchant` (`win`, `gain`, `from`, `at`), for the TSM tooling to fill the `To the enchanter` group.
- Fix: on Forever, `UnitName` returns the first name and the surname apart, so every "First Surname" character shared one entry and one role (a Bank showed `Mail -> Bank`). Characters are now keyed by the full name; the old shared entry is dropped once and each character re-registers at login. Run `/bagtriage bank` again on the Bank.
- `/bagtriage crafter <profession> <name>` takes names with a space.

## 0.1.1

- Optional crafter per profession (`/bagtriage crafter <profession> <name|none>`): the crafter banks that profession's materials, every other character mails them to the crafter.
- Group exceptions from the TSM plan: `Materials`Vendor-bought` stays where it is; `Outgrown tiers`, `Pristine Scale` and `Materials`Cooking` go to the Bank from every character.

## 0.1.0

- Baganator corner badge per item: Keep, Bank, Mail, Post, Sell or `?`, from the item's TSM group, this character's role and professions.
- Alt+Right-click menu to flag a wrong TSM group; red `!` on flagged items; flags clear once TSM agrees.
- Tooltip line with the action and the group path.
- `/bagtriage bank | character | flags`.
