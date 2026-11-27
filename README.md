# HeroLedger

A WoW Forever addon that writes down everything about your character: stats, gear, talents, spells, skills, reputation, quests, bags, bank and mail. One click copies it all, together with instructions for the AI, so you can paste it into any AI (ChatGPT, Claude, Gemini and others) for a second opinion on what to improve and what to chase next.

WoW addons can't use the internet, so nothing is sent anywhere unless you paste it somewhere yourself.

## Install

- **CurseForge app:** search for *Hero Ledger* with *World of Warcraft: Forever* selected, or open [its CurseForge page](https://www.curseforge.com/wow/addons/hero-ledger).
- **Manually:** download `HeroLedger-<version>-forever.zip` from the [latest release](https://github.com/sememtac/HeroLedger/releases/latest) and extract it into `World of Warcraft\_forever_\Interface\AddOns\`, so you end up with `...\AddOns\HeroLedger\HeroLedger.toc`.

Then restart the game. A `/reload` isn't enough for a newly installed addon.

## Use with a chat AI

1. **Open the export.** Click the HeroLedger book on the minimap (it's also in the minimap's addon list), or type `/heroledger export`.
2. **Copy it.** A window opens with everything already selected. Press **Ctrl+C**. The window shows how big it is, usually 20 to 50 KB, which fits the free versions of the big AIs.
3. **Paste it** into a new chat in ChatGPT, Claude.ai, Gemini or any other AI. Long pastes usually turn into an attachment; that's fine.
4. **Tell it what you want**, for example: "Follow the instructions at the top of what I pasted. My goals: solo leveling to 60 as Elemental, my talent plan is ...".

Open your bank and a mailbox now and then if you want them included; they can only be read while they're open. You need a keyboard for Ctrl+C.

## Use with an AI agent

Agents (Claude Code, Codex, Cursor and others) can read the saved file directly. Tell yours to read `AI-GUIDE.md` in your HeroLedger addon folder and look at your character. The file is `World of Warcraft\_forever_\WTF\Account\<YOUR ACCOUNT>\SavedVariables\HeroLedger.lua`. The game writes it only when you `/reload` or log out, so `/reload` before asking.

## When snapshots are taken

- At login.
- About 30 seconds after something changes: level, gear, quests, money, bags, talents, spells.
- When you open the export window, type `/heroledger`, or `/reload`.

## Commands

- `/heroledger export`: open the export window (same as the minimap button).
- `/heroledger`: take a snapshot now (it also asks the server for your `/played` time).
- `/heroledger status`: when the last snapshot was taken, and anything that failed.
- `/heroledger path`: where the saved file is, for AI agents.
- `/heroledger minimap`: hide or show the minimap button.
- `/heroledger help`: this list.

## What's in it

- **Character:** level, XP, rested XP, gold, zone, hearthstone, guild, time played.
- **Stats:** everything on the character sheet.
- **Gear:** each slot with stats, durability and the tooltip text, plus temporary weapon enchants.
- **Talents:** every talent with its rank, position and description, points spent, and the loadout code.
- **Spellbook:** the highest rank of each spell.
- **Skills:** professions, weapon skills and armor proficiencies.
- **Reputation and currencies.**
- **Quests:** objectives and rewards for everything in your log.
- **Inventory:** bags, bank, mail, buffs and totems.

The addon works out the exact answers itself, so the AI doesn't have to guess:
- what each wearable item in your bags, bank or quest rewards would change compared with what you're wearing;
- which requirements an item fails (the game's red tooltip lines, such as "Wands" or "Requires Level 45");
- how much XP your finished quests are worth;
- your empty and weakest gear slots.

Every character you play gets its own entry.

## Privacy

The export and the saved file contain your character's name, realm and guild, your gold, and everything in your bags. It's up to you who you share them with.

## Development

The stub test fakes the game's API and checks the snapshot, the export document and the window. Run `tests/run.sh` (or `tests/run.ps1`) from this folder; it needs `luajit` or Neovim (`nvim -l`). GitHub runs it on every push, and a `v*` tag builds the release zip and uploads it to CurseForge.

The libraries in `Libs/` (LibStub, CallbackHandler, LibDataBroker, LibDBIcon) are other people's work, under their own licenses; the rest is MIT.

WoW Forever only (Interface 16001).
