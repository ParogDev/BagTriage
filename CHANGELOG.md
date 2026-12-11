# Changelog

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
