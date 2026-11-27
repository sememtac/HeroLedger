-- HeroLedger
-- Writes down everything the game tells an addon about the current character (stats, gear, talents,
-- spells, skills, reputation, quests, bags, bank and more) into HeroLedgerDB, so the player can hand it to
-- any AI and work out what to improve and what to chase. It lands in
-- WTF\Account\<account>\SavedVariables\HeroLedger.lua (AI-GUIDE.md explains it to agents), and
-- Export.lua and Window.lua turn it into one document to paste into a chat AI.
-- The game only writes that file on logout or /reload, so a full snapshot is taken right then, and also
-- a few seconds after login and on /heroledger.
-- Things that are exact rather than a judgment call are worked out here, not left to the AI: what each
-- wearable item in the bags, bank and quest rewards would change against what's equipped, which
-- requirements an item fails (the tooltip's red lines), and XP from quests already finished.
-- Each section is collected in its own pcall: a section that fails keeps what it had last time and its
-- error goes in the record's `errors`; a single API that fails or doesn't exist goes in `apiErrors`.
-- The bank and the mailbox can only be read while they're open, so those sections are refreshed on each
-- visit and carry their own date. Time played is stored whenever the game reports it (/played).
-- Everything here only reads; no Blizzard frame or protected function is touched.

local ADDON_NAME, ns = ...;
local VERSION = C_AddOns.GetAddOnMetadata(ADDON_NAME, "Version") or "?"; -- the release packager fills in the TOC's

ns.VERSION = VERSION;
ns.readyCallbacks = {}; -- run once HeroLedgerDB is loaded (the minimap button)

local LOGIN_DELAY = 5; -- item, quest and talent data keeps arriving for a few seconds after login
local BANK_SCAN_DELAY = 0.5;
-- A quiet snapshot this long after something changes, at most one per delay: a real logout can't be
-- trusted to have the data (see CharacterLoaded), so this keeps what's saved recent.
local AUTO_SNAPSHOT_DELAY = 30;
local AUTO_SNAPSHOT_EVENTS = {
	"PLAYER_LEVEL_UP", "PLAYER_EQUIPMENT_CHANGED", "QUEST_ACCEPTED", "QUEST_TURNED_IN", "PLAYER_MONEY",
	"BAG_UPDATE_DELAYED", "TRAIT_CONFIG_UPDATED", "LEARNED_SPELL_IN_SKILL_LINE",
};
local MAX_AURAS = 40;
local MAX_ACTION_SLOT = 180;
local MAX_DEPTH = 12;
local MAX_ACCOUNT_MACROS = (Constants and Constants.MacroConsts and Constants.MacroConsts.MAX_ACCOUNT_MACROS) or 120;

local STAT_NAMES = { "Strength", "Agility", "Stamina", "Intellect", "Spirit" };
local SPELL_SCHOOLS = { [2] = "Holy", [3] = "Fire", [4] = "Nature", [5] = "Frost", [6] = "Shadow", [7] = "Arcane" };
local RESISTANCES = { [1] = "Holy", [2] = "Fire", [3] = "Nature", [4] = "Frost", [5] = "Shadow", [6] = "Arcane" };
local SEX_NAMES = { [1] = "Unknown", [2] = "Male", [3] = "Female" };
local BAG_IDS = { 0, 1, 2, 3, 4, 5, -1 }; -- backpack, bags, reagent bag, keyring (empty ones are skipped)

local GEAR_SLOTS = {
	{ 1, "Head" }, { 2, "Neck" }, { 3, "Shoulder" }, { 4, "Shirt" }, { 5, "Chest" }, { 6, "Waist" },
	{ 7, "Legs" }, { 8, "Feet" }, { 9, "Wrist" }, { 10, "Hands" }, { 11, "Finger 1" }, { 12, "Finger 2" },
	{ 13, "Trinket 1" }, { 14, "Trinket 2" }, { 15, "Back" }, { 16, "Main Hand" }, { 17, "Off Hand" },
	{ 18, "Ranged / Relic" }, { 19, "Tabard" },
};
local SLOT_NAMES = {};
for _, slot in ipairs(GEAR_SLOTS) do
	SLOT_NAMES[slot[1]] = slot[2];
end
local COSMETIC_SLOTS = { [4] = true, [19] = true }; -- shirt and tabard

-- The equipped slots an item would go in. A two-hander is compared against main hand + off hand together.
local SLOTS_FOR = {
	INVTYPE_HEAD = { 1 }, INVTYPE_NECK = { 2 }, INVTYPE_SHOULDER = { 3 }, INVTYPE_BODY = { 4 },
	INVTYPE_CHEST = { 5 }, INVTYPE_ROBE = { 5 }, INVTYPE_WAIST = { 6 }, INVTYPE_LEGS = { 7 },
	INVTYPE_FEET = { 8 }, INVTYPE_WRIST = { 9 }, INVTYPE_HAND = { 10 }, INVTYPE_FINGER = { 11, 12 },
	INVTYPE_TRINKET = { 13, 14 }, INVTYPE_CLOAK = { 15 }, INVTYPE_WEAPON = { 16 }, INVTYPE_2HWEAPON = { 16 },
	INVTYPE_WEAPONMAINHAND = { 16 }, INVTYPE_WEAPONOFFHAND = { 17 }, INVTYPE_SHIELD = { 17 },
	INVTYPE_HOLDABLE = { 17 }, INVTYPE_RANGED = { 18 }, INVTYPE_RANGEDRIGHT = { 18 }, INVTYPE_THROWN = { 18 },
	INVTYPE_RELIC = { 18 }, INVTYPE_TABARD = { 19 },
};

local function Print(text)
	print("|cff9fd8ffHeroLedger|r: " .. text);
end

-- API calls --------------------------------------------------------------------------------------------

local apiErrors = {};

local function Resolve(path)
	local value = _G;
	for part in string.gmatch(path, "[^%.]+") do
		if type(value) ~= "table" then
			return nil;
		end
		value = value[part];
	end
	return value;
end

local function ApiResults(path, ok, ...)
	if ok then
		return ...;
	end
	apiErrors[path] = tostring((...));
	return nil;
end

-- Calls a game API by name ("GetMoney", "C_Item.GetItemStats"). A missing function or an error gives nil
-- and is noted in apiErrors, so one odd API doesn't cost the whole section.
local function Api(path, ...)
	local fn = Resolve(path);
	if type(fn) ~= "function" then
		apiErrors[path] = "missing";
		return nil;
	end
	return ApiResults(path, pcall(fn, ...));
end

-- Saved data ---------------------------------------------------------------------------------------------

local IsSecret = issecretvalue or function() return false; end;

local function Round(value)
	if value ~= value or value == math.huge or value == -math.huge then
		return nil;
	end
	if value == math.floor(value) then
		return value;
	end
	return math.floor(value * 100 + 0.5) / 100;
end

-- Copies a section into plain saveable data: secret values (combat-restricted data), functions and
-- userdata are dropped, and fractions are rounded to two places so the file stays readable.
local function Clean(value, depth)
	if IsSecret(value) then
		return nil;
	end
	local kind = type(value);
	if kind == "number" then
		return Round(value);
	elseif kind == "string" or kind == "boolean" then
		return value;
	elseif kind == "table" and depth < MAX_DEPTH then
		local copy = {};
		for key, inner in pairs(value) do
			if not IsSecret(key) and (type(key) == "string" or type(key) == "number") then
				copy[key] = Clean(inner, depth + 1);
			end
		end
		return copy;
	end
	return nil;
end

local function Money(copper)
	if not copper then
		return nil;
	end
	return string.format("%dg %ds %dc", math.floor(copper / 10000), math.floor(copper / 100) % 100, copper % 100);
end

local function Sum(a, b)
	if a and b then
		return a + b;
	end
	return a or b;
end

local function NonEmpty(list)
	if list and next(list) then
		return list;
	end
	return nil;
end

local function EnumName(enum, value)
	if type(enum) == "table" then
		for key, enumValue in pairs(enum) do
			if enumValue == value then
				return key;
			end
		end
	end
	return value;
end

-- One value when every school has the same number (the usual case), otherwise the per-school table.
local function SameOrEach(bySchool)
	local first;
	for _, value in pairs(bySchool) do
		if first == nil then
			first = value;
		elseif value ~= first then
			return bySchool;
		end
	end
	return first;
end

-- Reads every row of a list whose collapsed headers hide their rows (skills, reputation, the quest log).
-- Collapsed headers are expanded first, bottom-up so the indices above stay valid (again until none are
-- left, for sub-headers that were hidden inside a collapsed header), and collapsed again afterwards,
-- bottom-up so sub-headers close before their parents, so the player's windows look the same.
local MAX_EXPAND_PASSES = 5;

local function ReadAllRows(list)
	local reopened = {};
	if list.expand and list.collapse then
		for _ = 1, MAX_EXPAND_PASSES do
			local expandedAny = false;
			for index = list.count(), 1, -1 do
				local row = list.row(index);
				if row and row.isHeader and row.isCollapsed then
					list.expand(index);
					reopened[row[list.name]] = true;
					expandedAny = true;
				end
			end
			if not expandedAny then
				break;
			end
		end
	end

	local ok, rows = pcall(function()
		local rows = {};
		for index = 1, list.count() do
			local row = list.row(index);
			if row then
				table.insert(rows, row);
			end
		end
		return rows;
	end);

	if next(reopened) then
		for index = list.count(), 1, -1 do
			local row = list.row(index);
			if row and row.isHeader and not row.isCollapsed and reopened[row[list.name]] then
				list.collapse(index);
			end
		end
	end

	if not ok then
		error(rows, 0);
	end
	return rows;
end

-- Items ---------------------------------------------------------------------------------------------------

local function QualityName(quality)
	return quality and _G["ITEM_QUALITY" .. quality .. "_DESC"] or nil;
end

-- Turns one of the game's format strings ("Durability %d / %d") into a pattern for its output, so the
-- tooltip filter below works in every client language.
local function FormatPattern(format)
	if type(format) ~= "string" or format == "" then
		return nil;
	end
	local pattern = string.gsub(format, "%%%%", "\1");
	pattern = string.gsub(pattern, "%%[%d%$%.]*[dsf]", "\0");
	pattern = string.gsub(pattern, "[%^%$%(%)%%%.%[%]%*%+%-%?]", "%%%0");
	pattern = string.gsub(pattern, "%z", ".-");
	pattern = string.gsub(pattern, "\1", "%%%%");
	return "^" .. pattern .. "$";
end

-- Tooltip lines the record already has in another form.
local DROPPED_LINES = {};
for _, text in ipairs({ ITEM_SOULBOUND, TRANSMOGRIFIED_HEADER }) do
	DROPPED_LINES[text] = true;
end
local DROPPED_PATTERNS = {};
for _, format in ipairs({ EQUIPMENT_SETS, DURABILITY_TEMPLATE, ITEM_MIN_LEVEL, ARMOR_TEMPLATE, ITEM_LEVEL }) do
	table.insert(DROPPED_PATTERNS, FormatPattern(format));
end

local function ColorIs(color, test)
	if type(color) ~= "table" then
		return false;
	end
	local r, g, b = color.r, color.g, color.b;
	if IsSecret(r) or IsSecret(g) or IsSecret(b) or type(r) ~= "number" or type(g) ~= "number" or type(b) ~= "number" then
		return false;
	end
	return test(r, g, b);
end

-- The game colours a requirement the character doesn't meet red ("Wands", "Plate", "Requires Level 50").
local function IsRed(color)
	return ColorIs(color, function(r, g, b) return r > 0.9 and g < 0.3 and b < 0.3; end);
end

local function IsWhite(color)
	return ColorIs(color, function(r, g, b) return r > 0.95 and g > 0.95 and b > 0.95; end);
end

local function IsDroppedLine(left, color, item)
	if DROPPED_LINES[left] then
		return true;
	end
	for _, pattern in ipairs(DROPPED_PATTERNS) do
		if string.match(left, pattern) then
			return true;
		end
	end
	if item and left == item.equipSlot then
		return true; -- "Head    Mail": slot and armor type are in the record
	end
	-- White "+9 Intellect" lines are in the stats; green ones are enchants, which the stats don't include.
	return IsWhite(color) and string.match(left, "^[%+%-]%d") ~= nil;
end

-- Returns the tooltip text the record doesn't already have (the Equip:, Use:, set and flavour lines,
-- weapon damage, Unique, Classes), and separately every red line, i.e. why the character can't use it.
local function TooltipLines(data, item)
	if not data or not data.lines then
		return nil, nil;
	end
	local lines, cannotUse = {}, {};
	local skipNext = false;
	for index, line in ipairs(data.lines) do
		local left, right = line.leftText, line.rightText;
		if IsSecret(left) or left == "" then
			left = nil;
		end
		if IsSecret(right) or right == "" then
			right = nil;
		end
		if left or right then
			if left and IsRed(line.leftColor) then
				table.insert(cannotUse, left);
			end
			if right and IsRed(line.rightColor) then
				table.insert(cannotUse, right);
			end
			-- The first line is the item's name; "Transmogrified to:" is followed by the look's name.
			local dropped = skipNext or index == 1 or (left ~= nil and IsDroppedLine(left, line.leftColor, item));
			skipNext = (left ~= nil and left == TRANSMOGRIFIED_HEADER);
			if not dropped then
				table.insert(lines, (left and right) and (left .. "    " .. right) or left or right);
			end
		end
	end
	return NonEmpty(lines), NonEmpty(cannotUse);
end

-- Item stats keyed by their display names ("Intellect", "Increases damage and healing ...").
local function ItemStats(link)
	local stats = Api("C_Item.GetItemStats", link);
	if not stats then
		return nil;
	end
	-- Some keys have no display string in Forever (ITEM_MOD_FROST_RESISTANCE_SHORT), and those can repeat a
	-- stat another key already gives (RESISTANCE4_NAME), so they're named from the key and only kept
	-- when nothing else gave that name.
	local named, fromKey = {}, {};
	for key, amount in pairs(stats) do
		local label = _G[key];
		if type(label) == "string" and label ~= "" then
			named[label] = amount;
		else
			label = string.gsub(string.gsub(string.gsub(key, "^ITEM_MOD_", ""), "_SHORT$", ""), "_", " ");
			label = string.gsub(string.lower(label), "(%a)(%a*)", function(first, rest) return string.upper(first) .. rest; end);
			fromKey[label] = amount;
		end
	end
	for label, amount in pairs(fromKey) do
		if named[label] == nil then
			named[label] = amount;
		end
	end
	return NonEmpty(named);
end

-- Returns the item's record and its equip location token (INVTYPE_HEAD...), for CompareToEquipped.
local function ItemRecord(link, detailed)
	local item = {};
	local itemID, _, _, instantEquipLoc = Api("C_Item.GetItemInfoInstant", link);
	item.id = itemID;
	local name, _, quality, itemLevel, minLevel, itemType, itemSubType, _, equipLoc, _, sellPrice = Api("C_Item.GetItemInfo", link);
	if not name and itemID then
		-- Not cached yet: ask for it so the next snapshot (at the latest, the one at logout) has it.
		Api("C_Item.RequestLoadItemDataByID", itemID);
	end
	equipLoc = equipLoc or instantEquipLoc;
	item.name = name or string.match(tostring(link), "%[(.-)%]");
	item.quality = QualityName(quality);
	item.itemLevel = Api("C_Item.GetDetailedItemLevelInfo", link) or itemLevel;
	if minLevel and minLevel > 1 then
		item.requiredLevel = minLevel;
	end
	item.type = itemType;
	item.subType = itemSubType;
	if equipLoc and equipLoc ~= "" then
		local label = _G[equipLoc] or equipLoc;
		if label ~= "" then
			item.equipSlot = label;
		end
	end
	if sellPrice and sellPrice > 0 then
		item.vendorPrice = Money(sellPrice);
	end
	if detailed then
		item.stats = ItemStats(link);
		item.enchantID = tonumber(string.match(tostring(link), "item:%d+:(%d+)"));
	end
	return item, equipLoc;
end

local equippedCache; -- slot ID -> { name, stats }; rebuilt for each snapshot

local function Equipped()
	if not equippedCache then
		equippedCache = {};
		for _, slot in ipairs(GEAR_SLOTS) do
			local link = Api("GetInventoryItemLink", "player", slot[1]);
			if link then
				local name = Api("C_Item.GetItemInfo", link) or string.match(link, "%[(.-)%]");
				equippedCache[slot[1]] = { name = name, stats = ItemStats(link) or {} };
			end
		end
	end
	return equippedCache;
end

-- Candidate's stats minus those of the equipped item(s) it would replace; unchanged stats are left out.
local function StatChange(stats, replaced)
	local change = {};
	for stat, amount in pairs(stats or {}) do
		change[stat] = amount;
	end
	for _, current in ipairs(replaced) do
		for stat, amount in pairs(current.stats) do
			change[stat] = (change[stat] or 0) - amount;
		end
	end
	for stat, amount in pairs(change) do
		if amount == 0 then
			change[stat] = nil;
		end
	end
	return change;
end

-- What equipping the item would change, per slot it fits (both rings, both trinkets, ...).
local function CompareToEquipped(stats, equipLoc)
	local slots = equipLoc and SLOTS_FOR[equipLoc];
	if not slots then
		return nil;
	end
	if equipLoc == "INVTYPE_WEAPON" and Api("CanDualWield") then
		slots = { 16, 17 };
	end
	local equipped = Equipped();
	local comparisons = {};
	for _, slotID in ipairs(slots) do
		local replaced = {};
		if equipped[slotID] then
			table.insert(replaced, equipped[slotID]);
		end
		if equipLoc == "INVTYPE_2HWEAPON" and equipped[17] then
			table.insert(replaced, equipped[17]);
		end
		local names = {};
		for _, current in ipairs(replaced) do
			table.insert(names, current.name or "?");
		end
		table.insert(comparisons, {
			slot = SLOT_NAMES[slotID],
			equipped = (#names > 0) and table.concat(names, " + ") or "empty",
			change = StatChange(stats, replaced),
		});
	end
	return comparisons;
end

-- An item that can be worn: its record with the comparison to what's equipped, the tooltip lines the
-- record doesn't cover, and the requirements it fails.
local function WearableRecord(link, tooltipData)
	local item, equipLoc = ItemRecord(link, true);
	item.vsEquipped = CompareToEquipped(item.stats, equipLoc);
	item.tooltip, item.cannotUse = TooltipLines(tooltipData, item);
	return item;
end

local function ScanContainer(bagID)
	local size = Api("C_Container.GetContainerNumSlots", bagID) or 0;
	if size == 0 then
		return nil;
	end
	local bag = { bagID = bagID, name = Api("C_Container.GetBagName", bagID), size = size, free = Api("C_Container.GetContainerNumFreeSlots", bagID), items = {} };
	for slot = 1, size do
		local info = Api("C_Container.GetContainerItemInfo", bagID, slot);
		if info and info.hyperlink then
			local item;
			if Api("C_Item.IsEquippableItem", info.hyperlink) then
				item = WearableRecord(info.hyperlink, Api("C_TooltipInfo.GetBagItem", bagID, slot));
			else
				item = ItemRecord(info.hyperlink, false);
			end
			item.slot = slot;
			if (info.stackCount or 1) > 1 then
				item.count = info.stackCount;
			end
			item.bound = info.isBound or nil;
			local questInfo = Api("C_Container.GetContainerItemQuestInfo", bagID, slot);
			if questInfo and questInfo.isQuestItem then
				item.quest = { questID = questInfo.questID, active = questInfo.isActive };
			end
			-- Quest items and anything with a Use: effect get their text too; Forever adds items (armor
			-- kits, quest starters) that no AI will know.
			if not item.tooltip and (item.quest or Api("C_Item.GetItemSpell", info.hyperlink)) then
				item.tooltip = (TooltipLines(Api("C_TooltipInfo.GetBagItem", bagID, slot), item));
			end
			table.insert(bag.items, item);
		end
	end
	return bag;
end

-- Sections ------------------------------------------------------------------------------------------------

-- Forever characters have a first name and a surname ("Catmemes Forever"). UnitName returns them as two
-- values (where retail returns the realm), and the first alone is shared by an account's characters.
local function PlayerName()
	local first, last = UnitName("player");
	if not first or first == "" or first == UNKNOWNOBJECT then
		return nil;
	end
	if last and last ~= "" and last ~= GetRealmName() then
		return first .. " " .. last;
	end
	return first;
end

local function CollectCharacter()
	local info = {};
	info.name = PlayerName();
	info.guid = Api("UnitGUID", "player");
	info.realm = GetRealmName();
	info.level = UnitLevel("player");
	info.class, info.classFile = UnitClass("player");
	info.race, info.raceFile = UnitRace("player");
	info.sex = SEX_NAMES[UnitSex("player")];
	info.faction = UnitFactionGroup("player");
	info.xp = UnitXP("player");
	info.xpToLevel = UnitXPMax("player");
	info.restedXP = Api("GetXPExhaustion");
	info.resting = Api("IsResting");
	info.money = GetMoney();
	info.moneyText = Money(info.money);

	local guildName, rankName, rankIndex = Api("GetGuildInfo", "player");
	if guildName then
		info.guild = { name = guildName, rank = rankName, rankIndex = rankIndex };
	end
	local titleID = Api("GetCurrentTitle");
	if titleID and titleID > 0 then
		info.title = Api("GetTitleName", titleID);
	end

	info.health = UnitHealth("player");
	info.healthMax = UnitHealthMax("player");
	info.power = UnitPower("player");
	info.powerMax = UnitPowerMax("player");
	info.powerType = select(2, UnitPowerType("player"));

	info.zone = Api("GetRealZoneText");
	info.subZone = Api("GetSubZoneText");
	local mapID = Api("C_Map.GetBestMapForUnit", "player");
	if mapID then
		local mapInfo = Api("C_Map.GetMapInfo", mapID);
		info.map = { id = mapID, name = mapInfo and mapInfo.name };
		local position = Api("C_Map.GetPlayerMapPosition", mapID, "player");
		if position then
			local x, y = position:GetXY();
			info.map.x, info.map.y = x * 100, y * 100;
		end
	end
	info.hearthstone = Api("GetBindLocation");

	local specIndex = Api("C_SpecializationInfo.GetSpecialization");
	if specIndex and specIndex > 0 then
		local _, specName, _, _, role = Api("C_SpecializationInfo.GetSpecializationInfo", specIndex);
		info.spec = { index = specIndex, name = specName, role = role };
	end
	info.dead = UnitIsDeadOrGhost("player") or nil;
	return info;
end

local combatRatingIndexes;

-- The CR_* constants (CR_HIT_SPELL = 8, ...), found once from the globals.
local function CombatRatingIndexes()
	if not combatRatingIndexes then
		combatRatingIndexes = {};
		for key, value in pairs(_G) do
			if type(key) == "string" and type(value) == "number" and value >= 1 and value <= 40 and string.match(key, "^CR_[%u_]+$") then
				combatRatingIndexes[string.sub(key, 4)] = value;
			end
		end
	end
	return combatRatingIndexes;
end

-- Mirrors what the Forever character sheet shows (Blizzard_UIPanels_Game\Camelot\PaperDollFrameStats.lua).
local function CollectStats()
	local stats = {};

	stats.primary = {};
	for index, name in ipairs(STAT_NAMES) do
		local stat, effective, posBuff, negBuff = UnitStat("player", index);
		-- The sheet's tooltip shows "effective (base +bonus -penalty)" with base worked out like this.
		stats.primary[name] = { value = effective, base = stat - posBuff - negBuff, bonus = posBuff, penalty = negBuff };
	end

	stats.armor = select(2, UnitArmor("player"));
	stats.resistances = {};
	for index, name in pairs(RESISTANCES) do
		stats.resistances[name] = select(3, UnitResistance("player", index));
	end

	local apBase, apPos, apNeg = UnitAttackPower("player");
	local mainMin, mainMax, offMin, offMax = UnitDamage("player");
	local mainSpeed, offSpeed = UnitAttackSpeed("player");
	stats.melee = {
		attackPower = apBase + apPos + apNeg,
		crit = Api("GetCritChance"),
		hit = Sum(Api("GetCombatRatingBonus", CR_HIT_MELEE), Api("GetHitModifier")),
		haste = Api("GetMeleeHaste"),
		expertise = Api("GetExpertise"),
		armorPenetration = Api("GetArmorPenetration"),
	};
	if mainSpeed and mainSpeed > 0 then
		stats.melee.mainHand = { min = mainMin, max = mainMax, speed = mainSpeed, dps = (mainMin + mainMax) / 2 / mainSpeed };
	end
	if offSpeed and offSpeed > 0 then
		stats.melee.offHand = { min = offMin, max = offMax, speed = offSpeed, dps = (offMin + offMax) / 2 / offSpeed };
	end

	local rangedSpeed, rangedMin, rangedMax = Api("UnitRangedDamage", "player");
	if rangedSpeed and rangedSpeed > 0 then
		local rapBase, rapPos, rapNeg = UnitRangedAttackPower("player");
		local rangedHaste, ammoHaste = Api("GetRangedHaste");
		stats.ranged = {
			attackPower = rapBase + rapPos + rapNeg,
			min = rangedMin, max = rangedMax, speed = rangedSpeed,
			dps = (rangedMin + rangedMax) / 2 / rangedSpeed,
			crit = Api("GetRangedCritChance"),
			hit = Sum(Api("GetCombatRatingBonus", CR_HIT_RANGED), Api("GetRangedHitModifier")),
			haste = Sum(rangedHaste, ammoHaste),
		};
	end

	local spell = {};
	local damage, crit = {}, {};
	for school, name in pairs(SPELL_SCHOOLS) do
		damage[name] = Api("GetSpellBonusDamage", school);
		crit[name] = Api("GetSpellCritChance", school);
	end
	spell.bonusDamage = SameOrEach(damage);
	spell.bonusHealing = Api("GetSpellBonusHealing");
	spell.crit = SameOrEach(crit);
	spell.critShownOnSheet = Api("GetSpellCritChance");
	spell.hit = Sum(Api("GetCombatRatingBonus", CR_HIT_SPELL), Api("GetSpellHitModifier"));
	spell.haste = Api("UnitSpellHaste", "player");
	spell.penetration = Api("GetSpellPenetration");
	if UnitPowerMax("player", Enum.PowerType.Mana) > 0 then
		-- Mana regen is per second from the API; the sheet shows it per 5 seconds.
		local notCasting, whileCasting = Api("GetManaRegen");
		if notCasting then
			spell.mp5 = { notCasting = notCasting * 5, whileCasting = whileCasting * 5 };
		end
		local fromSpirit = Api("GetManaRegenFromSpirit");
		if fromSpirit then
			spell.mp5FromSpirit = fromSpirit * 5;
		end
	end
	stats.spell = spell;

	-- Forever's sheet code calls GetEffectiveDefenseSkill, but the client doesn't have it (build 70938).
	local defenseSkill;
	if GetEffectiveDefenseSkill then
		defenseSkill = Api("GetEffectiveDefenseSkill", "player");
	else
		local base, modifier = Api("UnitDefenseSkill", "player");
		defenseSkill = Sum(base, modifier);
	end
	stats.defense = {
		skill = defenseSkill,
		dodge = Api("GetDodgeChance"),
		parry = Api("GetParryChance"),
		block = Api("GetBlockChance"),
		blockValue = Api("GetShieldBlock"),
	};

	local _, runSpeed = Api("GetUnitSpeed", "player");
	if runSpeed then
		stats.runSpeedPercent = runSpeed / (BASE_MOVEMENT_SPEED or 7) * 100;
	end

	local ratings = {};
	for name, index in pairs(CombatRatingIndexes()) do
		local rating = Api("GetCombatRating", index);
		if rating and rating > 0 then
			ratings[name] = { rating = rating, bonus = Api("GetCombatRatingBonus", index) };
		end
	end
	stats.combatRatings = NonEmpty(ratings);
	return stats;
end

local function CollectGear()
	local gear = { slots = {} };
	for _, slot in ipairs(GEAR_SLOTS) do
		local slotID, label = slot[1], slot[2];
		local link = Api("GetInventoryItemLink", "player", slotID);
		local entry;
		if link then
			entry = ItemRecord(link, true);
			local current, maximum = Api("GetInventoryItemDurability", slotID);
			if maximum and maximum > 0 then
				entry.durability = current .. "/" .. maximum;
			end
			entry.broken = Api("GetInventoryItemBroken", "player", slotID) or nil;
			entry.tooltip = (TooltipLines(Api("C_TooltipInfo.GetInventoryItem", "player", slotID), entry));
		else
			entry = { empty = true };
		end
		entry.slot = label;
		entry.slotID = slotID;
		table.insert(gear.slots, entry);
	end

	local ammo = Api("GetInventoryItemLink", "player", 0);
	if ammo then
		gear.ammo = ItemRecord(ammo, false);
		gear.ammo.count = Api("GetInventoryItemCount", "player", 0);
	end

	-- Temporary weapon enchants (Rockbiter, Flametongue, poisons, oils); the weapon's tooltip names them.
	local hasMain, mainExpires, mainCharges, mainID, hasOff, offExpires, offCharges, offID = Api("GetWeaponEnchantInfo");
	if hasMain then
		gear.mainHandEnchant = { minutesLeft = mainExpires / 60000, charges = mainCharges, enchantID = mainID };
	end
	if hasOff then
		gear.offHandEnchant = { minutesLeft = offExpires / 60000, charges = offCharges, enchantID = offID };
	end

	local _, averageEquipped = Api("GetAverageItemLevel");
	gear.averageItemLevel = averageEquipped;

	local sets = {};
	for _, setID in ipairs(Api("C_EquipmentSet.GetEquipmentSetIDs") or {}) do
		local name, _, _, isEquipped = Api("C_EquipmentSet.GetEquipmentSetInfo", setID);
		if name then
			table.insert(sets, { name = name, equipped = isEquipped or nil });
		end
	end
	gear.equipmentSets = NonEmpty(sets);
	return gear;
end

local function TalentName(configID, entryID)
	local entry = entryID and Api("C_Traits.GetEntryInfo", configID, entryID);
	local definition = entry and entry.definitionID and Api("C_Traits.GetDefinitionInfo", entry.definitionID);
	if not definition then
		return nil;
	end
	local name = definition.overrideName;
	if (not name or name == "") and definition.spellID then
		name = Api("C_Spell.GetSpellName", definition.spellID);
	end
	return name, definition.spellID;
end

-- Talent nodes come with pixel positions; turn them into the tier (row) and column of the whole tree
-- (Forever shows the class's three trees side by side as one tree, 4 columns each).
local function AssignTiers(talents)
	local function Ranks(field)
		local seen, values = {}, {};
		for _, talent in ipairs(talents) do
			local value = talent[field];
			if value and not seen[value] then
				seen[value] = true;
				table.insert(values, value);
			end
		end
		table.sort(values);
		local rankOf = {};
		for rank, value in ipairs(values) do
			rankOf[value] = rank;
		end
		return rankOf;
	end
	local tierOf, columnOf = Ranks("y"), Ranks("x");
	for _, talent in ipairs(talents) do
		talent.tier = talent.y and tierOf[talent.y];
		talent.column = talent.x and columnOf[talent.x];
		talent.x, talent.y = nil, nil;
	end
end

-- Top to bottom, left to right.
local function SortTalents(talents)
	table.sort(talents, function(a, b)
		if (a.tier or 0) ~= (b.tier or 0) then
			return (a.tier or 0) < (b.tier or 0);
		end
		return (a.column or 0) < (b.column or 0);
	end);
end

-- Forever's talents are a trait tree whose groups are the class's three talent trees.
local function CollectTalentConfig(configID)
	local configInfo = C_Traits.GetConfigInfo(configID);
	local treeID = configInfo and configInfo.treeIDs and configInfo.treeIDs[1];
	if not treeID then
		return { configID = configID, problem = "no talent tree for this config" };
	end
	local result = { configID = configID, name = configInfo.name, treeID = treeID, trees = {}, other = {} };
	result.importString = Api("C_Traits.GenerateImportString", configID);

	for _, currency in ipairs(Api("C_Traits.GetTreeCurrencyInfo", configID, treeID, false) or {}) do
		result.points = result.points or {};
		table.insert(result.points, { unspent = currency.quantity, max = currency.maxQuantity, spent = currency.spent });
	end

	local trees = {};
	for _, display in ipairs(Api("C_Traits.GetGroupDisplayInfoByTreeID", treeID) or {}) do
		trees[display.groupID] = { name = display.displayName, order = display.orderIndex, pointsSpent = 0, talents = {} };
	end

	local placed = {};
	for _, nodeID in ipairs(C_Traits.GetTreeNodes(treeID) or {}) do
		local node = Api("C_Traits.GetNodeInfo", configID, nodeID);
		if node and node.isVisible ~= false and node.entryIDs and #node.entryIDs > 0 then
			local entryID = (node.activeEntry and node.activeEntry.entryID) or node.entryIDs[1];
			local name, spellID = TalentName(configID, entryID);
			local rank = node.currentRank or node.activeRank or 0;
			-- canLearn: the node's requirements are met (it doesn't look at unspent points).
			local talent = {
				name = name, spellID = spellID, rank = rank, maxRank = node.maxRanks,
				canLearn = node.canPurchaseRank or nil, x = node.posX, y = node.posY,
			};
			talent.description = Api("C_Traits.GetTraitDescription", entryID, math.max(rank, 1));
			if #node.entryIDs > 1 then
				talent.choices = {};
				for _, choiceID in ipairs(node.entryIDs) do
					table.insert(talent.choices, (TalentName(configID, choiceID)) or tostring(choiceID));
				end
			end
			-- A node can be in several groups; the tree is whichever of them is a displayed tree.
			local tree;
			for _, groupID in ipairs(node.groupIDs or {}) do
				tree = tree or trees[groupID];
			end
			if tree then
				tree.pointsSpent = tree.pointsSpent + (node.ranksPurchased or rank);
				table.insert(tree.talents, talent);
			else
				talent.groupIDs = node.groupIDs;
				table.insert(result.other, talent);
			end
			table.insert(placed, talent);
		end
	end

	AssignTiers(placed);
	for _, tree in pairs(trees) do
		SortTalents(tree.talents);
		table.insert(result.trees, tree);
	end
	table.sort(result.trees, function(a, b) return (a.order or 0) < (b.order or 0); end);
	if #result.other > 0 then
		SortTalents(result.other);
	else
		result.other = nil;
	end
	return result;
end

local function CollectTalents()
	local talents = { specGroups = {} };
	talents.activeSpecGroup = Api("C_SpecializationInfo.GetActiveSpecGroup") or 1;
	talents.numSpecGroups = Api("GetNumSpecGroups") or 1;
	for group = 1, talents.numSpecGroups do
		local configID = Api("C_SpecializationInfo.GetCombatConfigIDForSpecGroup", group);
		if not configID and group == talents.activeSpecGroup then
			configID = Api("C_ClassTalents.GetActiveConfigID");
		end
		if configID then
			local ok, result = pcall(CollectTalentConfig, configID);
			if not ok then
				result = { configID = configID, problem = tostring(result) };
			end
			result.specGroup = group;
			result.active = (group == talents.activeSpecGroup);
			table.insert(talents.specGroups, result);
		end
	end
	return talents;
end

local function CollectSpells()
	local bank = Enum.SpellBookSpellBank.Player;
	local tabs = {};
	for lineIndex = 1, C_SpellBook.GetNumSpellBookSkillLines() do
		local line = C_SpellBook.GetSpellBookSkillLineInfo(lineIndex);
		if line and not line.shouldHide then
			-- One entry per spell: Forever lists every rank, so keep only the highest ("Rank 7").
			local tab = { name = line.name, spells = {} };
			local byName = {};
			for slot = line.itemIndexOffset + 1, line.itemIndexOffset + line.numSpellBookItems do
				local item = C_SpellBook.GetSpellBookItemInfo(slot, bank);
				if item then
					local subName = item.subName or "";
					local rank = tonumber(string.match(subName, "(%d+)"));
					local known = byName[item.name];
					if known and rank then
						if rank > (known.rank or 0) then
							known.rank, known.spellID = rank, item.spellID;
						end
					else
						local kind = EnumName(Enum.SpellBookItemType, item.itemType);
						known = {
							name = item.name,
							rank = rank,
							note = (not rank and subName ~= "" and subName) or nil, -- "Racial", "Passive"
							spellID = item.spellID,
							kind = (kind ~= "Spell" and kind) or nil, -- "FutureSpell" = not learned yet
							passive = item.isPassive or nil,
							offSpec = item.isOffSpec or nil,
						};
						byName[item.name] = known;
						table.insert(tab.spells, known);
					end
				end
			end
			table.insert(tabs, tab);
		end
	end
	return tabs;
end

-- Weapon skills, languages, armor proficiencies and professions (Forever has no GetProfessions).
local function CollectSkills()
	local rows = ReadAllRows({
		count = C_SkillInfo.GetNumSkillLines, row = C_SkillInfo.GetSkillLineInfo,
		expand = C_SkillInfo.ExpandSkillHeader, collapse = C_SkillInfo.CollapseSkillHeader, name = "name",
	});
	local skills, header = {}, nil;
	for _, row in ipairs(rows) do
		if row.isHeader then
			header = row.name;
		else
			table.insert(skills, {
				name = row.name, category = header, rank = row.rank, maxRank = row.maxRank,
				modifier = (row.modifier and row.modifier ~= 0 and row.modifier) or nil, skillID = row.skillID,
			});
		end
	end
	return skills;
end

local function CollectReputation()
	local rows = ReadAllRows({
		count = C_Reputation.GetNumFactions, row = C_Reputation.GetFactionDataByIndex,
		expand = C_Reputation.ExpandFactionHeader, collapse = C_Reputation.CollapseFactionHeader, name = "name",
	});
	local factions, header, subHeader = {}, nil, nil;
	for _, row in ipairs(rows) do
		if row.isHeader then
			if row.isChild then
				subHeader = row.name;
			else
				header, subHeader = row.name, nil;
			end
		end
		if not row.isHeader or row.isHeaderWithRep then
			local group = header;
			if row.isChild and subHeader and subHeader ~= row.name then
				group = (header and (header .. " > ") or "") .. subHeader;
			end
			local low, high = row.currentReactionThreshold or 0, row.nextReactionThreshold or 0;
			table.insert(factions, {
				name = row.name, group = group,
				standing = _G["FACTION_STANDING_LABEL" .. tostring(row.reaction)] or row.reaction,
				progress = (row.currentStanding - low) .. "/" .. (high - low),
				atWar = row.atWarWith or nil, watched = row.isWatched or nil, factionID = row.factionID,
			});
		end
	end
	return factions;
end

-- kind is "reward" or "choice", as the quest tooltip API names them.
local function RewardItem(name, count, itemID, kind, index, questID)
	local link = itemID and select(2, Api("C_Item.GetItemInfo", itemID));
	local item;
	if link and Api("C_Item.IsEquippableItem", link) then
		item = WearableRecord(link, Api("C_TooltipInfo.GetQuestLogItem", kind, index, questID));
	else
		item = { name = name, id = itemID };
		if itemID and not link then
			Api("C_Item.RequestLoadItemDataByID", itemID); -- for the next snapshot
		end
	end
	item.name = item.name or name;
	if count and count > 1 then
		item.count = count;
	end
	return item;
end

local function QuestRewards(questID)
	local rewards = {};
	local xp = Api("GetQuestLogRewardXP", questID);
	if xp and xp > 0 then
		rewards.xp = xp;
	end
	local money = Api("GetQuestLogRewardMoney", questID);
	if money and money > 0 then
		rewards.money = Money(money);
	end
	for index = 1, Api("GetNumQuestLogRewards", questID) or 0 do
		local name, _, count, _, _, itemID = Api("GetQuestLogRewardInfo", index, questID);
		rewards.items = rewards.items or {};
		table.insert(rewards.items, RewardItem(name, count, itemID, "reward", index, questID));
	end
	for index = 1, Api("GetNumQuestLogChoices", questID) or 0 do
		local name, _, count, _, _, itemID = Api("GetQuestLogChoiceInfo", index, questID);
		rewards.chooseOne = rewards.chooseOne or {};
		table.insert(rewards.chooseOne, RewardItem(name, count, itemID, "choice", index, questID));
	end
	return NonEmpty(rewards);
end

local function CollectQuests()
	local rows = ReadAllRows({
		count = C_QuestLog.GetNumQuestLogEntries, row = C_QuestLog.GetInfo,
		expand = ExpandQuestHeader, collapse = CollapseQuestHeader, name = "title",
	});
	local quests, header = {}, nil;
	for _, row in ipairs(rows) do
		if row.isHeader then
			header = row.title;
		elseif row.questID and not row.isHidden then
			local questID = row.questID;
			local quest = { id = questID, title = row.title, level = row.level, zone = header };
			if (row.suggestedGroup or 0) > 0 then
				quest.groupSize = row.suggestedGroup;
			end
			if Api("C_QuestLog.IsComplete", questID) then
				quest.status = "complete";
			elseif Api("C_QuestLog.IsFailed", questID) then
				quest.status = "failed";
			end
			local objectives = {};
			for _, objective in ipairs(Api("C_QuestLog.GetQuestObjectives", questID) or {}) do
				table.insert(objectives, {
					text = objective.text, done = objective.finished,
					have = objective.numFulfilled, need = objective.numRequired,
				});
			end
			quest.objectives = NonEmpty(objectives);
			quest.rewards = QuestRewards(questID);
			table.insert(quests, quest);
		end
	end
	return quests;
end

local function CollectCompletedQuests()
	local completed = C_QuestLog.GetAllCompletedQuestIDs() or {};
	table.sort(completed);
	return { count = #completed, questIDs = completed };
end

local function CollectBags()
	local bags = { containers = {}, freeSlots = 0, totalSlots = 0 };
	for _, bagID in ipairs(BAG_IDS) do
		local bag = ScanContainer(bagID);
		if bag then
			table.insert(bags.containers, bag);
			bags.totalSlots = bags.totalSlots + bag.size;
			bags.freeSlots = bags.freeSlots + (bag.free or 0);
		end
	end
	return bags;
end

local function CollectBank()
	local bank = { tabs = {} };
	if Enum.BankType then
		for _, bankType in ipairs({ "Character", "Account" }) do
			local typeValue = Enum.BankType[bankType];
			if typeValue and Api("C_Bank.CanViewBank", typeValue) then
				for _, tab in ipairs(Api("C_Bank.FetchPurchasedBankTabData", typeValue) or {}) do
					local bag = ScanContainer(tab.ID);
					if bag then
						bag.name = tab.name;
						bag.bank = bankType;
						table.insert(bank.tabs, bag);
					end
				end
			end
		end
	end
	if #bank.tabs == 0 and Enum.BagIndex then
		-- No tab data: try the character bank tab containers directly.
		for index = 1, 9 do
			local bagID = Enum.BagIndex["CharacterBankTab_" .. index];
			local bag = bagID and ScanContainer(bagID);
			if bag then
				bag.bank = "Character";
				table.insert(bank.tabs, bag);
			end
		end
	end
	return bank;
end

local function CollectMail()
	local shown, total = GetInboxNumItems();
	local mail = { shown = shown, total = total, letters = {} };
	for index = 1, shown do
		local _, _, sender, subject, money, cod, daysLeft, hasItem = GetInboxHeaderInfo(index);
		local letter = { from = sender, subject = subject, daysLeft = daysLeft };
		if money and money > 0 then
			letter.money = Money(money);
		end
		if cod and cod > 0 then
			letter.cod = Money(cod);
		end
		if hasItem then
			letter.items = {};
			for attachment = 1, ATTACHMENTS_MAX_RECEIVE or 16 do
				local name, itemID, _, count = Api("GetInboxItem", index, attachment);
				if name then
					table.insert(letter.items, { name = name, id = itemID, count = (count and count > 1 and count) or nil });
				end
			end
		end
		table.insert(mail.letters, letter);
	end
	return mail;
end

local function CollectCurrencies()
	local currencies = {};
	for index = 1, Api("C_CurrencyInfo.GetCurrencyListSize") or 0 do
		local info = Api("C_CurrencyInfo.GetCurrencyListInfo", index);
		if info and not info.isHeader then
			local currency = { name = info.name, amount = info.quantity, id = info.currencyID };
			if (info.maxQuantity or 0) > 0 then
				currency.max = info.maxQuantity;
			end
			if info.canEarnPerWeek then
				currency.thisWeek = (info.quantityEarnedThisWeek or 0) .. "/" .. (info.maxWeeklyQuantity or 0);
			end
			table.insert(currencies, currency);
		end
	end
	return currencies;
end

local function AuraList(filter)
	local list = {};
	local now = GetTime();
	for index = 1, MAX_AURAS do
		local aura = Api("C_UnitAuras.GetAuraDataByIndex", "player", index, filter);
		if not aura then
			break;
		end
		local entry = { name = aura.name, spellID = aura.spellId, source = aura.sourceUnit };
		if (aura.applications or 0) > 1 then
			entry.stacks = aura.applications;
		end
		if (aura.expirationTime or 0) > 0 then
			entry.secondsLeft = aura.expirationTime - now;
		end
		table.insert(list, entry);
	end
	return list;
end

local function CollectAuras()
	local auras = { buffs = AuraList("HELPFUL"), debuffs = NonEmpty(AuraList("HARMFUL")) };
	local totems = {};
	local now = GetTime();
	for slot = 1, MAX_TOTEMS or 4 do
		local haveTotem, name, startTime, duration = Api("GetTotemInfo", slot);
		if haveTotem and name and name ~= "" then
			table.insert(totems, { slot = slot, name = name, secondsLeft = startTime + duration - now });
		end
	end
	auras.totems = NonEmpty(totems);
	return auras;
end

-- What's on the action bars (including the gamepad crossbar pages and the totem bar).
local function CollectActionBars()
	local actions = {};
	for slot = 1, MAX_ACTION_SLOT do
		if Api("HasAction", slot) then
			local actionType, id, subType = Api("GetActionInfo", slot);
			local action = { slot = slot, type = actionType, id = id, subType = (subType ~= "" and subType) or nil };
			if actionType == "spell" then
				action.name = Api("C_Spell.GetSpellName", id);
			elseif actionType == "item" then
				action.name = Api("C_Item.GetItemNameByID", id);
			elseif actionType == "summonmount" then
				action.name = Api("C_MountJournal.GetMountInfoByID", id);
			end
			-- Macros report the spell or item they show, so their own name comes from the button text.
			if actionType == "macro" or not action.name then
				action.label = Api("GetActionText", slot);
			end
			table.insert(actions, action);
		end
	end
	return actions;
end

local function CollectMacros()
	local macros = {};
	local numAccount, numCharacter = Api("GetNumMacros");
	local function Add(index, scope)
		local name, _, body = Api("GetMacroInfo", index);
		if name then
			table.insert(macros, { name = name, scope = scope, body = body });
		end
	end
	for index = 1, numAccount or 0 do
		Add(index, "account");
	end
	for index = 1, numCharacter or 0 do
		Add(MAX_ACCOUNT_MACROS + index, "character");
	end
	return macros;
end

local function CollectPet()
	if not UnitExists("pet") then
		return nil;
	end
	return { name = UnitName("pet"), level = UnitLevel("pet"), family = Api("UnitCreatureFamily", "pet") };
end

-- Sums and lists worked out from the other sections, so an AI doesn't have to add them up itself.
local function CollectDerived(record)
	local derived = {};

	local character = record.character;
	if character and character.xp and (character.xpToLevel or 0) > 0 then
		derived.xp = {
			remaining = character.xpToLevel - character.xp,
			percentOfLevel = character.xp / character.xpToLevel * 100,
			fromFinishedQuests = 0,
		};
	end
	local ready, failed = {}, {};
	for _, quest in ipairs(record.quests or {}) do
		if quest.status == "complete" then
			table.insert(ready, quest.title);
			if derived.xp then
				derived.xp.fromFinishedQuests = derived.xp.fromFinishedQuests + ((quest.rewards and quest.rewards.xp) or 0);
			end
		elseif quest.status == "failed" then
			table.insert(failed, quest.title);
		end
	end
	derived.questsReadyToTurnIn = NonEmpty(ready);
	derived.failedQuests = NonEmpty(failed);

	-- Empty slots and the three lowest item levels equipped (shirt and tabard don't count).
	local empty, worn = {}, {};
	for _, slot in ipairs((record.gear and record.gear.slots) or {}) do
		if not COSMETIC_SLOTS[slot.slotID] then
			if slot.empty then
				table.insert(empty, slot.slot);
			elseif slot.itemLevel then
				table.insert(worn, slot);
			end
		end
	end
	table.sort(worn, function(a, b) return a.itemLevel < b.itemLevel; end);
	local lowest = {};
	for index = 1, math.min(3, #worn) do
		local slot = worn[index];
		table.insert(lowest, string.format("%s: %s (item level %d)", slot.slot, slot.name or "?", slot.itemLevel));
	end
	derived.gear = { emptySlots = NonEmpty(empty), lowestItemLevel = NonEmpty(lowest) };
	return derived;
end

local SECTIONS = {
	{ "character", CollectCharacter },
	{ "stats", CollectStats },
	{ "gear", CollectGear },
	{ "talents", CollectTalents },
	{ "spells", CollectSpells },
	{ "skills", CollectSkills },
	{ "reputation", CollectReputation },
	{ "quests", CollectQuests },
	{ "completedQuests", CollectCompletedQuests },
	{ "bags", CollectBags },
	{ "currencies", CollectCurrencies },
	{ "auras", CollectAuras },
	{ "actionBars", CollectActionBars },
	{ "macros", CollectMacros },
	{ "pet", CollectPet },
	{ "derived", CollectDerived }, -- last: it reads the sections above
};

-- Snapshots -----------------------------------------------------------------------------------------------

local function CharacterKey()
	return (PlayerName() or "?") .. "-" .. (GetRealmName() or "?");
end

-- On a real logout the game can clear the character before PLAYER_LOGOUT (a snapshot then sees no health,
-- no stats and no bags), while a /reload still has everything. A snapshot that sees no living character
-- with a backpack is skipped, so it can't replace good data.
local function CharacterLoaded()
	local ok, loaded = pcall(function()
		return PlayerName() ~= nil and (UnitHealthMax("player") or 0) > 0
			and (C_Container.GetContainerNumSlots(0) or 0) > 0;
	end);
	return ok and loaded;
end

local function CharacterRecord()
	HeroLedgerDB.characters = HeroLedgerDB.characters or {};
	local key = CharacterKey();
	local record = HeroLedgerDB.characters[key];
	if not record then
		record = {};
		HeroLedgerDB.characters[key] = record;
	end
	HeroLedgerDB.lastCharacter = key;
	return record;
end

local function Stamp()
	return date("%Y-%m-%d %H:%M:%S");
end

-- Collects one section into the record; returns false (keeping the old contents) if it failed.
local function RunSection(record, errors, name, collect)
	local ok, result = pcall(collect, record);
	if ok then
		record[name] = Clean(result, 0);
		errors[name] = nil;
	else
		errors[name] = tostring(result) .. (record[name] and " (kept the previous snapshot of this section)" or "");
	end
	return ok;
end

-- Takes the full snapshot, or just the named sections (a set) when `only` is given. Returns the sections
-- that failed, or nil when the character isn't loaded and nothing was taken.
local function Snapshot(reason, only)
	if not CharacterLoaded() then
		return nil;
	end
	local record = CharacterRecord();
	local errors = record.errors or {};
	apiErrors = {};
	equippedCache = nil;
	local started = debugprofilestop();
	local failed = {};
	for _, section in ipairs(SECTIONS) do
		local name = section[1];
		if not only or only[name] then
			if not RunSection(record, errors, name, section[2]) then
				table.insert(failed, name);
			end
		end
	end
	record.errors = NonEmpty(errors);
	record.apiErrors = NonEmpty(Clean(apiErrors, 0));
	local _, build, _, interface = GetBuildInfo();
	record.meta = {
		date = Stamp(), time = time(), reason = reason, partial = only and true or nil,
		addonVersion = VERSION, build = build, interface = interface,
		milliseconds = debugprofilestop() - started,
	};
	return failed;
end

local pendingReason, pendingReport;

local function TakeSnapshot(reason, report)
	if InCombatLockdown() then
		pendingReason, pendingReport = reason, report or pendingReport;
		if report then
			Print("in combat - the snapshot will be taken when combat ends.");
		end
		return;
	end
	pendingReason, pendingReport = nil, nil;
	local failed = Snapshot(reason);
	if report then
		if not failed then
			Print("your character isn't fully loaded yet - try again in a moment.");
		elseif #failed == 0 then
			Print(string.format("snapshot taken (%d sections). /reload or log out to write it to disk.", #SECTIONS));
		else
			Print(string.format("snapshot taken, but %d of %d sections failed: %s. /reload or log out to write it to disk.", #failed, #SECTIONS, table.concat(failed, ", ")));
		end
	end
end

-- For the export window.
ns.Print = Print;
ns.TakeSnapshot = TakeSnapshot;

-- This character's record, after a fresh snapshot when that's possible (not in combat).
function ns.FreshRecord()
	if not InCombatLockdown() then
		Snapshot("export");
	end
	return HeroLedgerDB.characters and HeroLedgerDB.characters[CharacterKey()];
end

local function SaveExtra(name, collect)
	if not CharacterLoaded() then
		return;
	end
	local record = CharacterRecord();
	apiErrors = {};
	equippedCache = nil;
	local ok, result = pcall(collect);
	if ok then
		result = Clean(result, 0);
		result.date = Stamp();
		result.apiErrors = NonEmpty(Clean(apiErrors, 0));
		record[name] = result;
		record[name .. "Error"] = nil;
	else
		record[name .. "Error"] = Stamp() .. ": " .. tostring(result);
	end
end

local autoSnapshotQueued = false;

local function QueueAutoSnapshot()
	if autoSnapshotQueued then
		return;
	end
	autoSnapshotQueued = true;
	C_Timer.After(AUTO_SNAPSHOT_DELAY, function()
		autoSnapshotQueued = false;
		TakeSnapshot("update");
	end);
end

local bankOpen, bankScanQueued = false, false;

local function QueueBankScan()
	if bankScanQueued then
		return;
	end
	bankScanQueued = true;
	C_Timer.After(BANK_SCAN_DELAY, function()
		bankScanQueued = false;
		if bankOpen then
			SaveExtra("bank", CollectBank);
		end
	end);
end

local function PrintStatus()
	local record = HeroLedgerDB.characters and HeroLedgerDB.characters[CharacterKey()];
	if not record or not record.meta then
		Print("no snapshot yet for this character. Type /heroledger to take one.");
		return;
	end
	Print(string.format("last snapshot %s (%s).", record.meta.date or "?", record.meta.reason or "?"));
	if record.errors then
		for name, message in pairs(record.errors) do
			Print("  " .. name .. " failed: " .. message);
		end
	end
	Print("  bank: " .. ((record.bank and record.bank.date) or "not seen yet - open your bank once"));
	Print("  mail: " .. ((record.mail and record.mail.date) or "not seen yet - open a mailbox once"));
	Print("  time played: " .. ((record.played and record.played.date) or "not seen yet - type /played"));
end

-- Events --------------------------------------------------------------------------------------------------

local frame = CreateFrame("Frame");
frame:RegisterEvent("ADDON_LOADED");
frame:RegisterEvent("PLAYER_ENTERING_WORLD");
frame:RegisterEvent("PLAYER_LOGOUT");
frame:RegisterEvent("PLAYER_REGEN_ENABLED");
frame:RegisterEvent("BANKFRAME_OPENED");
frame:RegisterEvent("BANKFRAME_CLOSED");
frame:RegisterEvent("PLAYERBANKSLOTS_CHANGED");
frame:RegisterEvent("BAG_UPDATE_DELAYED");
frame:RegisterEvent("MAIL_INBOX_UPDATE");
frame:RegisterEvent("TIME_PLAYED_MSG");
local autoSnapshotEvents = {};
for _, event in ipairs(AUTO_SNAPSHOT_EVENTS) do
	-- Registering an event the client doesn't have is an error; skip any a future build drops.
	if not (C_EventUtils and C_EventUtils.IsEventValid) or C_EventUtils.IsEventValid(event) then
		frame:RegisterEvent(event);
		autoSnapshotEvents[event] = true;
	end
end

frame:SetScript("OnEvent", function(self, event, ...)
	if autoSnapshotEvents[event] then
		QueueAutoSnapshot(); -- BAG_UPDATE_DELAYED also goes on to the bank scan below
	end
	if event == "ADDON_LOADED" then
		if ... == ADDON_NAME then
			HeroLedgerDB = HeroLedgerDB or {};
			HeroLedgerDB.version = 1;
			HeroLedgerDB.characters = HeroLedgerDB.characters or {};
			self:UnregisterEvent("ADDON_LOADED");
			-- A problem in the window code mustn't stop the snapshots; report it the usual way.
			for _, callback in ipairs(ns.readyCallbacks) do
				local ok, problem = pcall(callback);
				if not ok and geterrorhandler then
					geterrorhandler()(problem);
				end
			end
		end
	elseif event == "PLAYER_ENTERING_WORLD" then
		local isInitialLogin, isReloadingUi = ...;
		if isInitialLogin or isReloadingUi then
			C_Timer.After(LOGIN_DELAY, function() TakeSnapshot("login"); end);
		end
	elseif event == "PLAYER_LOGOUT" then
		if InCombatLockdown() then
			-- Combat data can be secret: keep the last full snapshot and refresh only the basics.
			Snapshot("logout in combat", { character = true });
		else
			Snapshot("logout");
		end
	elseif event == "PLAYER_REGEN_ENABLED" then
		if pendingReason then
			TakeSnapshot(pendingReason, pendingReport);
		end
	elseif event == "BANKFRAME_OPENED" then
		bankOpen = true;
		QueueBankScan();
	elseif event == "BANKFRAME_CLOSED" then
		bankOpen = false;
	elseif event == "PLAYERBANKSLOTS_CHANGED" or event == "BAG_UPDATE_DELAYED" then
		if bankOpen then
			QueueBankScan();
		end
	elseif event == "MAIL_INBOX_UPDATE" then
		SaveExtra("mail", CollectMail);
	elseif event == "TIME_PLAYED_MSG" and CharacterLoaded() then
		local total, thisLevel = ...;
		CharacterRecord().played = {
			date = Stamp(), totalHours = Round(total / 3600), thisLevelHours = Round(thisLevel / 3600),
			totalSeconds = total, thisLevelSeconds = thisLevel,
		};
	end
end);

SLASH_HEROLEDGER1 = "/heroledger";
SlashCmdList.HEROLEDGER = function(msg)
	msg = string.lower(strtrim(msg or ""));
	if msg == "status" then
		PrintStatus();
	elseif msg == "export" then
		if ns.ToggleExport then
			ns.ToggleExport();
		end
	elseif msg == "minimap" then
		if ns.ToggleMinimapButton then
			ns.ToggleMinimapButton();
		end
	elseif msg == "path" then
		-- The account folder's name isn't available to addons.
		Print("your data file is World of Warcraft\\_forever_\\WTF\\Account\\<your account>\\SavedVariables\\HeroLedger.lua");
		Print("it's written when you /reload or log out. AI agents: point them at AI-GUIDE.md in the addon's folder.");
	elseif msg == "help" then
		Print("/heroledger export - the window to copy everything for your AI (same as the minimap button)");
		Print("/heroledger - take a snapshot now (and ask the server for /played)");
		Print("/heroledger status - when the last snapshot was taken and anything that failed");
		Print("/heroledger path - where the data file is, for AI agents");
		Print("/heroledger minimap - hide or show the minimap button");
	else
		TakeSnapshot("manual", true);
		Api("RequestTimePlayed");
	end
end
