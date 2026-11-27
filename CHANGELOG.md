# HeroLedger

## 1.0.0

- First public version. HeroLedger writes down everything about your character - stats, gear, talents,
  spells, skills, reputation, quests, bags, bank and mail - so you can ask any AI what to improve and what
  to chase next.
- The minimap button (also in the minimap's addon list) or `/heroledger export` opens a window with the
  whole export already selected: press Ctrl+C and paste it into ChatGPT, Claude, Gemini or any chat AI.
  The instructions for the AI come with it. The window shows how big it is, usually 20 to 40 KB.
- AI agents (Claude Code, Codex, Cursor and others) can read the saved file directly: AI-GUIDE.md in the
  addon folder tells them where it is and what each field means.
- Worked out for you, so the AI doesn't guess: what each wearable item in your bags, bank and quest rewards
  would change against what you wear, which requirements an item fails, the XP waiting in finished quests,
  and your empty and weakest gear slots.
- Snapshots at login, about 30 seconds after something changes, and on `/heroledger`. Open your bank and a
  mailbox now and then to include them. Every character gets its own entry.
- Commands: `/heroledger` (snapshot now), `export`, `status`, `path`, `minimap`, `help`.
