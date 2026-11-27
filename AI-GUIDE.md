# HeroLedger guide for AI agents

You're an AI agent with access to the player's files (Claude Code, Codex, Cursor or similar), and they've asked you to look at their WoW Forever character. HeroLedger is an addon that writes their character's data to disk. Here's how to use it.

(Players using a chat AI don't need this file. The addon's minimap button copies the same data, with instructions, as one Markdown document.)

1. **Find the data file.** It's at `<WoW folder>/_forever_/WTF/Account/<ACCOUNT>/SavedVariables/HeroLedger.lua`.
   - Search for `_forever_/WTF/Account/*/SavedVariables/HeroLedger.lua` under the WoW folder. The usual Windows location is `C:\Program Files (x86)\World of Warcraft`, but many players install elsewhere, so ask if you can't find it.
   - `HeroLedger.lua.bak` next to it is the previous version.
2. **Check it's fresh.** The game writes the file only when the player types `/reload` or logs out. Look at `HeroLedgerDB.characters[HeroLedgerDB.lastCharacter].meta.date`. If it's older than what they're asking about, ask them to `/reload` first.
3. **Check for problems before analyzing.** Read the record's `meta`, `errors` (sections that failed; their contents are from an earlier snapshot) and `apiErrors` (single values the game didn't provide).
4. **Follow the analysis instructions in `Prompt.lua`** in the addon folder (`<WoW folder>/_forever_/Interface/AddOns/HeroLedger/Prompt.lua`). They're the text of `PROMPT_CORE`, between `[==[` and `]==]`: game context, how to analyze, how to answer. The in-game export starts with the same text. The fields of the saved file are explained below.
5. **Optional extra sources** in the same SavedVariables folder, if the player has those addons:
   - `Pawn.lua`: the stat weights the player uses.
   - `XToLevelF.lua`: XP history per level.
   - Guide addons (for example Zygor or Guidelime): where they are in their leveling route.
   - Per-character files are under `WTF/Account/<ACCOUNT>/<realm folder>/<character>/SavedVariables/`.
6. **The file is a Lua table**, so read it as text or parse it. Item and spell IDs can be looked up in Classic databases, but Forever changed many items and talents, so the file's own stats and tooltip text win.
7. **Don't edit the file.** The game overwrites it at the next logout or `/reload`, and changes made while the game is running are lost.

## The saved file's fields

- `HeroLedgerDB.characters` has one record per character, keyed `"Name Surname-Realm"` (Forever names have a surname). `lastCharacter` is the one played most recently. Use it unless the player names another.
- `meta.reason` says what took the snapshot: `login`, `update` (after something changed), `manual`, `export`, `logout`.
- `derived` is worked out by the addon from the rest. Use these numbers instead of recomputing them:
  - `xp.remaining` and `xp.percentOfLevel`.
  - `xp.fromFinishedQuests`: XP waiting in quests that are ready to hand in.
  - `questsReadyToTurnIn` and `failedQuests`.
  - `gear.emptySlots` and `gear.lowestItemLevel`.
- `character`: level, XP, rested XP, money (in copper; `moneyText` is readable), zone and map position (0-100), hearthstone, guild.
- `stats`: what the character sheet shows.
  - `primary.<Stat>.value` is the total; `base` is without gear and buffs.
  - `spell.bonusDamage` is one number when all schools are equal; otherwise it's per school.
  - `spell.crit` includes base crit.
  - Every `hit` value is **bonus** hit from gear and talents, not the total chance to hit.
  - `spell.mp5.notCasting` and `whileCasting` are mana per 5 seconds outside and inside the five-second rule.
  - Percentages are already percent: 7.85 means 7.85%.
- `gear.slots`: every slot with the item's `name`, `itemLevel`, `stats` (as the game counts them), `durability`, `enchantID`, and `tooltip`.
  - `tooltip` holds only the lines the record doesn't already have: Equip and Use effects, set bonuses, weapon damage, enchants, Unique, class restrictions.
  - `mainHandEnchant` and `offHandEnchant` are temporary weapon enchants; the weapon's tooltip names them.
- `talents.specGroups`: the group with `active = true` is in use. `points` gives spent and unspent points.
  - `trees` are the three sections, each with `pointsSpent` and `talents`.
  - Each talent has `rank` and `maxRank`; `tier` (row, from the top); and `column`, counted across the whole tree (columns 1-4 are the first section, 5-8 the second, 9-12 the third).
  - `description` is the text at the current rank, or at rank 1 if not taken.
  - `canLearn` means its requirements are met; it ignores whether a point is free.
  - `other` holds talents the addon couldn't place in a section; their `column` tells you which section.
  - `importString` is the game's own loadout code.
- `spells`: the spellbook by tab, one entry per spell with the highest `rank` known. `kind = "FutureSpell"` means not learned yet.
- `skills`: professions, weapon skills (`rank`/`maxRank`), armor proficiencies, languages. A profession can appear twice with different `skillID`s; it's the same skill.
- `quests`: the quest log.
  - Each quest has `level`, `zone` (the quest log header it's under) and `objectives` (`have`/`need`).
  - `status` is `complete` (ready to hand in) or `failed`.
  - `rewards` has `xp`, `money`, `items` (you get all) and `chooseOne` (you pick one).
- `bags`, plus `bank` and `mail`. The bank and mail each have their own `date`, because they're only updated when the player opens them.
- Every wearable item in bags, bank and quest rewards has two extra fields:
  - `vsEquipped`: for each slot the item could go in, what's equipped there (`"empty"` if nothing, `"A + B"` when a two-hander would replace main hand and off hand), and `change`, the stat difference if it were worn (positive is a gain). An empty `change` means no stat difference.
  - `cannotUse`: requirements the character doesn't meet, exactly as the game shows them in red, such as `"Wands"`, `"Plate"`, `"Requires Level 45"` or `"Classes: Mage"`. Never recommend such an item unless the only problem is level, and then say at which level.
- Also: `reputation`, `currencies`, `auras` (buffs at snapshot time, and active totems), `actionBars`, `macros`, `completedQuests` (a count plus IDs) and `played` (hours).
