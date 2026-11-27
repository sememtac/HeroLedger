-- HeroLedger export
-- Turns a character record into one Markdown document for any AI: the instructions first (Prompt.lua),
-- then the data as headings and "-" lists. WoW's edit boxes read "|" as the start of a formatting code,
-- so the document never contains one (no Markdown tables) and the game's own codes are stripped from
-- every piece of text. Action bars, macros and completed quest IDs are left out: they're noise to an AI.

local ADDON_NAME, ns = ...;

local STAT_ORDER = { "Strength", "Agility", "Stamina", "Intellect", "Spirit" };
local SKIPPED_SKILL_CATEGORIES = { ["Languages"] = true, ["Class Skills"] = true };
local COLUMNS_PER_SECTION = 4;

-- Text without WoW's escape codes, on one line, with no "|" left.
local function Plain(text)
	if text == nil then
		return "";
	end
	text = tostring(text);
	text = string.gsub(text, "|4([^:;]*):([^;]*);", "%2"); -- "|4Sec:Sec;": singular or plural
	text = string.gsub(text, "|c%x%x%x%x%x%x%x%x", "");
	text = string.gsub(text, "|cn[^:]*:", "");
	text = string.gsub(text, "|r", "");
	text = string.gsub(text, "|H.-|h(.-)|h", "%1");
	text = string.gsub(text, "|[TA].-|[ta]", "");
	text = string.gsub(text, "|", "/");
	text = string.gsub(text, "%s*[\r\n]+%s*", " ");
	text = string.gsub(text, "^%s+", "");
	text = string.gsub(text, "%s+$", "");
	return text;
end

-- 83521 -> "83,521"; 7.854 -> "7.85".
local function Num(value)
	if type(value) ~= "number" then
		return Plain(value);
	end
	local text;
	if value == math.floor(value) then
		text = string.format("%d", value);
	else
		text = string.format("%.2f", value);
		text = string.gsub(text, "0+$", "");
		text = string.gsub(text, "%.$", "");
	end
	local sign, whole, fraction = string.match(text, "^(-?)(%d+)(.*)$");
	if not whole then
		return text;
	end
	whole = string.reverse((string.gsub(string.reverse(whole), "(%d%d%d)", "%1,")));
	whole = string.gsub(whole, "^,", "");
	return sign .. whole .. fraction;
end

local function Percent(value)
	return Num(value) .. "%";
end

local function Join(parts, separator)
	local kept = {};
	for _, part in ipairs(parts) do
		if part and part ~= "" then
			table.insert(kept, part);
		end
	end
	return table.concat(kept, separator or ", ");
end

local function SortedKeys(map)
	local keys = {};
	for key in pairs(map or {}) do
		table.insert(keys, key);
	end
	table.sort(keys, function(a, b) return tostring(a) < tostring(b); end);
	return keys;
end

-- "12 Spell Power, 9 Intellect", or with signed = true "+12 Spell Power, -9 Spirit".
local function StatText(stats, signed)
	local parts = {};
	for _, stat in ipairs(SortedKeys(stats)) do
		local amount = stats[stat];
		local text = Num(amount);
		if signed and type(amount) == "number" and amount > 0 then
			text = "+" .. text;
		end
		table.insert(parts, text .. " " .. Plain(stat));
	end
	return table.concat(parts, ", ");
end

-- A per-school table as "50 (Nature 144)": the most common value, then the schools that differ.
local function SchoolText(value, suffix)
	suffix = suffix or "";
	if type(value) ~= "table" then
		return Num(value) .. suffix;
	end
	local counts, common = {}, nil;
	for _, amount in pairs(value) do
		counts[amount] = (counts[amount] or 0) + 1;
		if not common or counts[amount] > counts[common] then
			common = amount;
		end
	end
	local others = {};
	for _, school in ipairs(SortedKeys(value)) do
		if value[school] ~= common then
			table.insert(others, Plain(school) .. " " .. Num(value[school]) .. suffix);
		end
	end
	local text = Num(common) .. suffix;
	if #others > 0 then
		text = text .. " (" .. table.concat(others, ", ") .. ")";
	end
	return text;
end

local function Add(out, text)
	table.insert(out, text);
end

-- Items ---------------------------------------------------------------------------------------------------

local function ItemTitle(item, withSlot)
	local kind = Join({ item.quality, item.subType }, " ");
	local details = { kind };
	if withSlot then
		table.insert(details, item.equipSlot);
	end
	if item.itemLevel then
		table.insert(details, "item level " .. Num(item.itemLevel));
	end
	if item.requiredLevel then
		table.insert(details, "requires level " .. Num(item.requiredLevel));
	end
	local title = Plain(item.name or ("item " .. tostring(item.id or "?")));
	local detailText = Join(details);
	if detailText ~= "" then
		title = title .. " (" .. detailText .. ")";
	end
	if item.count then
		title = title .. " x" .. Num(item.count);
	end
	return title;
end

-- The item's line, then indented lines for its comparisons, failed requirements and tooltip text.
local function AddItem(out, item, indent, prefix, withSlot)
	local line = indent .. "- " .. (prefix or "") .. ItemTitle(item, withSlot);
	if item.stats and next(item.stats) then
		line = line .. ": " .. StatText(item.stats);
	end
	if type(item.durability) == "string" then
		local current, maximum = string.match(item.durability, "^(%d+)/(%d+)$");
		if current and current ~= maximum then
			line = line .. ". Durability " .. item.durability;
		end
	end
	if item.broken then
		line = line .. ". BROKEN";
	end
	Add(out, line);
	local inner = indent .. "  ";
	if item.cannotUse then
		Add(out, inner .. "- CAN'T USE: " .. Join(item.cannotUse));
	end
	for _, comparison in ipairs(item.vsEquipped or {}) do
		local change = (comparison.change and next(comparison.change)) and StatText(comparison.change, true) or "same stats";
		Add(out, string.format("%s- vs %s (%s): %s", inner, Plain(comparison.slot), Plain(comparison.equipped), change));
	end
	for _, text in ipairs(item.tooltip or {}) do
		Add(out, inner .. "- " .. Plain(text));
	end
end

-- Sections ------------------------------------------------------------------------------------------------

local function CharacterSection(out, record)
	local c = record.character;
	if not c then
		return;
	end
	Add(out, "## Character");
	local who = string.format("- %s: level %s %s %s", Plain(c.name), Num(c.level), Plain(c.race), Plain(c.class));
	if c.sex then
		who = who .. " (" .. Plain(c.sex) .. ")";
	end
	Add(out, who .. ", " .. Plain(c.faction) .. ". Realm: " .. Plain(c.realm));
	if c.spec and c.spec.name then
		Add(out, "- Specialization: " .. Plain(c.spec.name));
	end
	if c.guild then
		Add(out, string.format("- Guild: %s (rank %s)", Plain(c.guild.name), Plain(c.guild.rank)));
	end
	local derived = record.derived or {};
	if derived.xp then
		Add(out, string.format("- XP: %s of %s (%s), %s still needed for level %s. Rested XP: %s",
			Num(c.xp), Num(c.xpToLevel), Percent(derived.xp.percentOfLevel), Num(derived.xp.remaining),
			Num((c.level or 0) + 1), Num(c.restedXP or 0)));
	end
	if derived.questsReadyToTurnIn then
		Add(out, string.format("- Quests ready to hand in: %d, worth %s XP together",
			#derived.questsReadyToTurnIn, Num(derived.xp and derived.xp.fromFinishedQuests or 0)));
	end
	Add(out, "- Money: " .. Plain(c.moneyText or Num(c.money)));
	local place = Join({ c.subZone, c.zone });
	if c.map and c.map.x then
		place = place .. string.format(" (%s, %s)", Num(c.map.x), Num(c.map.y));
	end
	Add(out, "- Location: " .. Plain(place) .. ". Hearthstone: " .. Plain(c.hearthstone or "?"));
	local resources = { "Health " .. Num(c.healthMax) };
	if c.powerMax and c.powerMax > 0 then
		local power = string.lower(Plain(c.powerType or "power")); -- "MANA" -> "Mana"
		table.insert(resources, string.upper(string.sub(power, 1, 1)) .. string.sub(power, 2) .. " " .. Num(c.powerMax));
	end
	Add(out, "- " .. Join(resources) .. " (maximum)");
	if record.played then
		Add(out, string.format("- Time played: %s hours, %s at this level (as of %s)",
			Num(record.played.totalHours), Num(record.played.thisLevelHours), Plain(record.played.date)));
	end
	if record.completedQuests and record.completedQuests.count then
		Add(out, "- Quests completed so far: " .. Num(record.completedQuests.count));
	end
end

local function StatsSection(out, s)
	if not s then
		return;
	end
	Add(out, "## Stats (as the character sheet shows them)");
	local primary = {};
	for _, name in ipairs(STAT_ORDER) do
		local stat = s.primary and s.primary[name];
		if stat then
			table.insert(primary, string.format("%s %s (base %s)", name, Num(stat.value), Num(stat.base)));
		end
	end
	Add(out, "- " .. Join(primary));
	local resistances = {};
	for _, school in ipairs(SortedKeys(s.resistances)) do
		if (s.resistances[school] or 0) ~= 0 then
			table.insert(resistances, school .. " " .. Num(s.resistances[school]));
		end
	end
	Add(out, "- Armor " .. Num(s.armor) .. ". Resistances: " .. (#resistances > 0 and table.concat(resistances, ", ") or "all 0"));
	local spell = s.spell;
	if spell then
		Add(out, string.format("- Spells: bonus damage %s, bonus healing %s, crit %s, bonus hit %s, haste %s, spell penetration %s",
			SchoolText(spell.bonusDamage), Num(spell.bonusHealing), SchoolText(spell.crit, "%"),
			Percent(spell.hit or 0), Percent(spell.haste or 0), Num(spell.penetration or 0)));
		if spell.mp5 then
			local fromSpirit = spell.mp5FromSpirit and (", " .. Num(spell.mp5FromSpirit) .. " of it from Spirit") or "";
			Add(out, string.format("- Mana per 5 seconds: %s when not casting, %s while casting (the five-second rule)%s",
				Num(spell.mp5.notCasting), Num(spell.mp5.whileCasting), fromSpirit));
		end
	end
	local melee = s.melee;
	if melee then
		local line = string.format("- Melee: attack power %s, crit %s, bonus hit %s, haste %s, expertise %s",
			Num(melee.attackPower), Percent(melee.crit or 0), Percent(melee.hit or 0), Percent(melee.haste or 0), Num(melee.expertise or 0));
		for _, hand in ipairs({ { "main hand", melee.mainHand }, { "off hand", melee.offHand } }) do
			local weapon = hand[2];
			if weapon then
				line = line .. string.format("; %s %s-%s damage, speed %s (%s damage per second)",
					hand[1], Num(weapon.min), Num(weapon.max), Num(weapon.speed), Num(weapon.dps));
			end
		end
		Add(out, line);
	end
	local ranged = s.ranged;
	if ranged then
		Add(out, string.format("- Ranged: attack power %s, %s-%s damage, speed %s (%s damage per second), crit %s, bonus hit %s",
			Num(ranged.attackPower), Num(ranged.min), Num(ranged.max), Num(ranged.speed), Num(ranged.dps),
			Percent(ranged.crit or 0), Percent(ranged.hit or 0)));
	end
	local defense = s.defense;
	if defense then
		Add(out, string.format("- Defense: skill %s, dodge %s, parry %s, block %s (block value %s)",
			Num(defense.skill or "?"), Percent(defense.dodge or 0), Percent(defense.parry or 0),
			Percent(defense.block or 0), Num(defense.blockValue or 0)));
	end
	if s.runSpeedPercent and s.runSpeedPercent ~= 100 then
		Add(out, "- Run speed: " .. Percent(s.runSpeedPercent) .. " of normal");
	end
	local ratings = {};
	for _, name in ipairs(SortedKeys(s.combatRatings)) do
		local rating = s.combatRatings[name];
		table.insert(ratings, string.format("%s %s (+%s)", name, Num(rating.rating), Percent(rating.bonus or 0)));
	end
	if #ratings > 0 then
		Add(out, "- Combat ratings: " .. table.concat(ratings, ", "));
	end
end

local function GearSection(out, record)
	local gear = record.gear;
	if not gear or not gear.slots then
		return;
	end
	Add(out, "## Equipped gear" .. (gear.averageItemLevel and (" (average item level " .. Num(gear.averageItemLevel) .. ")") or ""));
	for _, slot in ipairs(gear.slots) do
		if slot.empty then
			Add(out, "- " .. Plain(slot.slot) .. ": empty");
		else
			AddItem(out, slot, "", Plain(slot.slot) .. ": ", false);
		end
	end
	if gear.ammo then
		AddItem(out, gear.ammo, "", "Ammo: ", false);
	end
	for _, hand in ipairs({ { "main hand", gear.mainHandEnchant }, { "off hand", gear.offHandEnchant } }) do
		if hand[2] then
			Add(out, string.format("- Temporary enchant on the %s, %s minutes left (the weapon's lines name it)", hand[1], Num(hand[2].minutesLeft)));
		end
	end
	local derivedGear = record.derived and record.derived.gear;
	if derivedGear then
		if derivedGear.emptySlots then
			Add(out, "- Empty slots: " .. Join(derivedGear.emptySlots));
		end
		if derivedGear.lowestItemLevel then
			Add(out, "- Lowest item levels: " .. Join(derivedGear.lowestItemLevel, "; "));
		end
	end
end

local function SortByPosition(talents)
	table.sort(talents, function(a, b)
		if (a.tier or 0) ~= (b.tier or 0) then
			return (a.tier or 0) < (b.tier or 0);
		end
		return (a.column or 0) < (b.column or 0);
	end);
end

local function TalentsSection(out, talents)
	local groups = talents and talents.specGroups;
	if not groups or #groups == 0 then
		Add(out, "## Talents");
		Add(out, "- None (talents start at level 10)");
		return;
	end
	local group = groups[1];
	for _, candidate in ipairs(groups) do
		if candidate.active then
			group = candidate;
		end
	end
	local points = group.points and group.points[1];
	local heading = "## Talents";
	if points then
		heading = heading .. string.format(": %s of %s points spent, %s unspent", Num(points.spent), Num(points.max), Num(points.unspent));
	end
	Add(out, heading);
	if (talents.numSpecGroups or 1) > 1 then
		Add(out, string.format("- Spec group %s of %s is active", Num(group.specGroup or 1), Num(talents.numSpecGroups)));
	end
	if group.problem then
		Add(out, "- Couldn't read the talent tree: " .. Plain(group.problem));
		return;
	end

	-- Talents the addon couldn't place in a section go by column, when the tree has the usual
	-- three sections of four columns.
	local sections = {};
	for _, tree in ipairs(group.trees or {}) do
		local section = { name = tree.name, order = tree.order or 0, talents = {} };
		for _, talent in ipairs(tree.talents or {}) do
			table.insert(section.talents, talent);
		end
		table.insert(sections, section);
	end
	table.sort(sections, function(a, b) return a.order < b.order; end);
	local leftover = {};
	for _, talent in ipairs(group.other or {}) do
		local index = talent.column and math.ceil(talent.column / COLUMNS_PER_SECTION);
		if #sections == 3 and index and sections[index] and talent.column <= 3 * COLUMNS_PER_SECTION then
			table.insert(sections[index].talents, talent);
		else
			table.insert(leftover, talent);
		end
	end
	if #leftover > 0 then
		table.insert(sections, { name = "Other talents", talents = leftover });
	end

	for _, section in ipairs(sections) do
		SortByPosition(section.talents);
		local spent = 0;
		for _, talent in ipairs(section.talents) do
			spent = spent + (talent.rank or 0);
		end
		Add(out, string.format("### %s: %s points", Plain(section.name), Num(spent)));
		for _, talent in ipairs(section.talents) do
			local line = string.format("- Tier %s, column %s: %s %s/%s", Num(talent.tier or "?"), Num(talent.column or "?"),
				Plain(talent.name or "?"), Num(talent.rank or 0), Num(talent.maxRank or "?"));
			if talent.canLearn and (talent.rank or 0) < (talent.maxRank or 0) then
				line = line .. " (can learn)";
			end
			if talent.choices then
				line = line .. ". Choice of: " .. Join(talent.choices);
			end
			if talent.description then
				line = line .. ". " .. Plain(talent.description);
			end
			Add(out, line);
		end
	end
	if group.importString then
		Add(out, "- Loadout code (the game's talent import string): " .. Plain(group.importString));
	end
end

local function SpellsSection(out, tabs)
	if not tabs then
		return;
	end
	Add(out, "## Spells known (highest rank of each)");
	for _, tab in ipairs(tabs) do
		local order, byName = {}, {};
		for _, spell in ipairs(tab.spells or {}) do
			-- Older snapshots kept every rank as text ("Rank 7"); keep the highest of each spell.
			local rank = tonumber(spell.rank) or tonumber(string.match(tostring(spell.rank or ""), "(%d+)"));
			local note = spell.note or ((not rank and type(spell.rank) == "string") and spell.rank or nil);
			local known = byName[spell.name];
			if not known then
				known = { name = spell.name, rank = rank, note = note, future = spell.kind == "FutureSpell" };
				byName[spell.name] = known;
				table.insert(order, known);
			elseif rank and rank > (known.rank or 0) then
				known.rank = rank;
			end
		end
		local names = {};
		for _, spell in ipairs(order) do
			local text = Plain(spell.name);
			if spell.rank then
				text = text .. " " .. spell.rank;
			end
			if spell.note then
				text = text .. " (" .. Plain(spell.note) .. ")";
			end
			if spell.future then
				text = text .. " (not learned yet)";
			end
			table.insert(names, text);
		end
		Add(out, "- " .. Plain(tab.name) .. ": " .. table.concat(names, ", "));
	end
end

local function SkillsSection(out, skills)
	if not skills then
		return;
	end
	Add(out, "## Skills");
	local order, byCategory = {}, {};
	for _, skill in ipairs(skills) do
		local category = skill.category or "Other";
		if not SKIPPED_SKILL_CATEGORIES[category] then
			local entry = byCategory[category];
			if not entry then
				entry = { name = category, skills = {}, seen = {} };
				byCategory[category] = entry;
				table.insert(order, entry);
			end
			if not entry.seen[skill.name] then -- Forever lists each profession twice
				entry.seen[skill.name] = true;
				if (skill.maxRank or 0) > 1 then
					table.insert(entry.skills, string.format("%s %s/%s", Plain(skill.name), Num(skill.rank), Num(skill.maxRank)));
				else
					table.insert(entry.skills, Plain(skill.name));
				end
			end
		end
	end
	for _, entry in ipairs(order) do
		Add(out, "- " .. Plain(entry.name) .. ": " .. table.concat(entry.skills, ", "));
	end
end

local function AddQuest(out, quest)
	local line = string.format("- %s (level %s, %s)", Plain(quest.title), Num(quest.level or "?"), Plain(quest.zone or "?"));
	if quest.status == "complete" then
		line = line .. ": READY TO HAND IN";
	elseif quest.status == "failed" then
		line = line .. ": FAILED (abandon it and pick it up again)";
	else
		local objectives = {};
		for _, objective in ipairs(quest.objectives or {}) do
			table.insert(objectives, Plain(objective.text));
		end
		if #objectives > 0 then
			line = line .. ": " .. table.concat(objectives, "; ");
		end
	end
	if quest.groupSize then
		line = line .. ". Group quest (" .. Num(quest.groupSize) .. " players)";
	end
	local rewards = quest.rewards or {};
	local plain = {};
	if rewards.xp then
		table.insert(plain, Num(rewards.xp) .. " XP");
	end
	if rewards.money then
		table.insert(plain, Plain(rewards.money));
	end
	if #plain > 0 then
		line = line .. ". Rewards: " .. table.concat(plain, ", ");
	end
	Add(out, line);
	for _, item in ipairs(rewards.items or {}) do
		AddItem(out, item, "  ", "You also get: ", true);
	end
	if rewards.chooseOne then
		Add(out, "  - Choose one of:");
		for _, item in ipairs(rewards.chooseOne) do
			AddItem(out, item, "    ", nil, true);
		end
	end
end

local function QuestsSection(out, quests)
	if not quests then
		return;
	end
	local ready = 0;
	for _, quest in ipairs(quests) do
		if quest.status == "complete" then
			ready = ready + 1;
		end
	end
	Add(out, string.format("## Quest log (%d quests, %d ready to hand in)", #quests, ready));
	-- Ready ones first, then the rest in quest log order.
	for _, wanted in ipairs({ true, false }) do
		for _, quest in ipairs(quests) do
			if (quest.status == "complete") == wanted then
				AddQuest(out, quest);
			end
		end
	end
end

-- Wearable items in full, usable and quest items with their text, everything else as a list of names.
local function AddContainers(out, containers)
	local wearable, usable, other = {}, {}, {};
	for _, bag in ipairs(containers or {}) do
		for _, item in ipairs(bag.items or {}) do
			if item.vsEquipped or item.stats then
				table.insert(wearable, item);
			elseif item.tooltip then
				table.insert(usable, item);
			else
				table.insert(other, item);
			end
		end
	end
	if #wearable > 0 then
		Add(out, "Wearable:");
		for _, item in ipairs(wearable) do
			AddItem(out, item, "", nil, true);
		end
	end
	if #usable > 0 then
		Add(out, "Usable and quest items:");
		for _, item in ipairs(usable) do
			AddItem(out, item, "", nil, false);
		end
	end
	if #other > 0 then
		local names = {};
		for _, item in ipairs(other) do
			table.insert(names, Plain(item.name or item.id) .. (item.count and (" x" .. Num(item.count)) or ""));
		end
		Add(out, "Everything else: " .. table.concat(names, ", "));
	end
end

local function BagsSection(out, bags)
	if not bags then
		return;
	end
	Add(out, string.format("## Bags (%s of %s slots free)", Num(bags.freeSlots), Num(bags.totalSlots)));
	AddContainers(out, bags.containers);
end

local function BankSection(out, bank)
	if not bank then
		Add(out, "## Bank");
		Add(out, "- Not seen yet (the player hasn't opened the bank since installing HeroLedger)");
		return;
	end
	Add(out, "## Bank (as of " .. Plain(bank.date) .. ")");
	AddContainers(out, bank.tabs);
end

local function MailSection(out, mail)
	if not mail or not mail.letters or #mail.letters == 0 then
		return;
	end
	Add(out, "## Mail (as of " .. Plain(mail.date) .. ")");
	for _, letter in ipairs(mail.letters) do
		local parts = {};
		if letter.money then
			table.insert(parts, "money " .. Plain(letter.money));
		end
		if letter.cod then
			table.insert(parts, "COD " .. Plain(letter.cod));
		end
		if letter.items then
			local items = {};
			for _, item in ipairs(letter.items) do
				table.insert(items, Plain(item.name) .. (item.count and (" x" .. Num(item.count)) or ""));
			end
			table.insert(parts, "items: " .. table.concat(items, ", "));
		end
		if letter.daysLeft then
			table.insert(parts, Num(letter.daysLeft) .. " days left");
		end
		Add(out, string.format("- From %s: %s (%s)", Plain(letter.from or "?"), Plain(letter.subject or ""), Join(parts, "; ")));
	end
end

local function ReputationSection(out, reputation)
	if not reputation or #reputation == 0 then
		return;
	end
	Add(out, "## Reputation");
	local order, byGroup = {}, {};
	for _, faction in ipairs(reputation) do
		local group = faction.group or "Other";
		if not byGroup[group] then
			byGroup[group] = {};
			table.insert(order, group);
		end
		local text = string.format("%s %s %s", Plain(faction.name), Plain(faction.standing), Plain(faction.progress));
		if faction.atWar then
			text = text .. " (at war)";
		end
		table.insert(byGroup[group], text);
	end
	for _, group in ipairs(order) do
		Add(out, "- " .. Plain(group) .. ": " .. table.concat(byGroup[group], "; "));
	end
end

local function OtherSection(out, record)
	local lines = {};
	local currencies = {};
	for _, currency in ipairs(record.currencies or {}) do
		table.insert(currencies, Plain(currency.name) .. " " .. Num(currency.amount) .. (currency.max and (" of " .. Num(currency.max)) or ""));
	end
	if #currencies > 0 then
		table.insert(lines, "- Currencies: " .. table.concat(currencies, ", "));
	end
	local auras = record.auras or {};
	for _, kind in ipairs({ { "Buffs", auras.buffs }, { "Debuffs", auras.debuffs } }) do
		local names = {};
		for _, aura in ipairs(kind[2] or {}) do
			local details = {};
			if aura.stacks then
				table.insert(details, Num(aura.stacks) .. " stacks");
			end
			if aura.secondsLeft then
				table.insert(details, Num(math.floor(aura.secondsLeft / 60 + 0.5)) .. " min left");
			end
			table.insert(names, Plain(aura.name) .. (#details > 0 and (" (" .. table.concat(details, ", ") .. ")") or ""));
		end
		if #names > 0 then
			table.insert(lines, "- " .. kind[1] .. " at snapshot time: " .. table.concat(names, ", "));
		end
	end
	local totems = {};
	for _, totem in ipairs(auras.totems or {}) do
		table.insert(totems, Plain(totem.name));
	end
	if #totems > 0 then
		table.insert(lines, "- Totems down at snapshot time: " .. table.concat(totems, ", "));
	end
	if record.pet then
		table.insert(lines, string.format("- Pet: %s, level %s %s", Plain(record.pet.name), Num(record.pet.level), Plain(record.pet.family or "")));
	end
	if #lines > 0 then
		Add(out, "## Other");
		for _, line in ipairs(lines) do
			Add(out, line);
		end
	end
end

local function ProblemsSection(out, record)
	if not record.errors and not record.apiErrors then
		return;
	end
	Add(out, "## Data problems");
	for _, name in ipairs(SortedKeys(record.errors)) do
		Add(out, "- Section " .. name .. " failed: " .. Plain(record.errors[name]));
	end
	for _, name in ipairs(SortedKeys(record.apiErrors)) do
		Add(out, "- The game didn't provide " .. name .. " (" .. Plain(record.apiErrors[name]) .. ")");
	end
end

-- The whole document for one character record.
function ns.BuildExport(record)
	local out = {};
	local c = record.character or {};
	local meta = record.meta or {};
	Add(out, string.format("# HeroLedger export: %s, level %s %s %s (WoW Forever)", Plain(c.name or "?"), Num(c.level or "?"), Plain(c.race or ""), Plain(c.class or "")));
	Add(out, "");
	Add(out, string.format("Snapshot taken %s by HeroLedger %s, game build %s.", Plain(meta.date or "?"), Plain(meta.addonVersion or ns.VERSION or "?"), Plain(meta.build or "?")));
	Add(out, "");
	Add(out, "## Instructions for the AI");
	Add(out, "");
	Add(out, ns.PROMPT_CORE or "");
	Add(out, "## How to read the data below");
	Add(out, "");
	Add(out, ns.EXPORT_LEGEND or "");
	Add(out, "---");
	Add(out, "");
	Add(out, "# Character data");
	local sections = {
		function() CharacterSection(out, record); end,
		function() ProblemsSection(out, record); end,
		function() StatsSection(out, record.stats); end,
		function() GearSection(out, record); end,
		function() TalentsSection(out, record.talents); end,
		function() SpellsSection(out, record.spells); end,
		function() SkillsSection(out, record.skills); end,
		function() QuestsSection(out, record.quests); end,
		function() BagsSection(out, record.bags); end,
		function() BankSection(out, record.bank); end,
		function() MailSection(out, record.mail); end,
		function() ReputationSection(out, record.reputation); end,
		function() OtherSection(out, record); end,
	};
	for _, section in ipairs(sections) do
		-- One section going wrong costs only that section, and says so.
		local before = #out;
		local ok, problem = pcall(section);
		if not ok then
			for index = #out, before + 1, -1 do
				table.remove(out, index);
			end
			Add(out, "- (HeroLedger couldn't write one section here: " .. Plain(problem) .. ")");
		end
		if #out > before then
			Add(out, "");
		end
	end
	Add(out, "# End of data");
	local text = table.concat(out, "\n");
	return (string.gsub(text, "|", "/"));
end
