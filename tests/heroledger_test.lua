-- Stub test for HeroLedger: fakes the Forever API, loads the addon, and checks the snapshot, the export
-- document and the export window.
-- Run from the addon folder: tests/run.sh, or nvim -l tests/heroledger_test.lua . [sample-output.txt]   (or any Lua 5.1 / LuaJIT)

local ADDON_DIR = arg[1] or ".";
local passed, failed = 0, 0;
local function check(name, condition)
	if condition then
		passed = passed + 1;
	else
		failed = failed + 1;
		io.stdout:write("FAIL: " .. name .. "\n");
	end
end

-- Fake secret value: issecretvalue recognises it, and any comparison on it errors like the real thing.
local SECRET = setmetatable({}, {
	__lt = function() error("attempt to compare a secret value"); end,
	__le = function() error("attempt to compare a secret value"); end,
	__add = function() error("attempt to perform arithmetic on a secret value"); end,
});
issecretvalue = function(value) return value == SECRET; end

date, time = os.date, os.time;
strtrim = function(s) return (s:gsub("^%s+", ""):gsub("%s+$", "")); end
local printed = {};
print = function(text) table.insert(printed, text); end
debugprofilestop = function() return os.clock() * 1000; end
GetTime = function() return 1000; end
GetBuildInfo = function() return "1.60.1", "70790", "Nov 4 2026", 16001; end
-- The TOC's version, as the release packager or the installer fills it in.
C_AddOns = { GetAddOnMetadata = function(addon, field) if addon == "HeroLedger" and field == "Version" then return "1.2.3-dev"; end end };
SlashCmdList = {};

local timers = {};
C_Timer = { After = function(_, fn) table.insert(timers, fn); end };
-- One auto-snapshot event the client "doesn't have", to check it isn't registered.
C_EventUtils = { IsEventValid = function(event) return event ~= "LEARNED_SPELL_IN_SKILL_LINE"; end };
local function runTimers()
	local pending = timers;
	timers = {};
	for _, fn in ipairs(pending) do fn(); end
end

local inCombat = false;
InCombatLockdown = function() return inCombat; end

-- Frames: any method not defined here is a no-op. The first frame created is the addon's event frame.
local frame;
local createdFrames = {};
local function NewFrame(kind, name)
	local object = { kind = kind, name = name, events = {}, scripts = {}, shown = true, text = "" };
	function object:RegisterEvent(event) self.events[event] = true; end
	function object:UnregisterEvent(event) self.events[event] = nil; end
	function object:SetScript(script, fn) self.scripts[script] = fn; end
	function object:GetScript(script) return self.scripts[script]; end
	function object:Show() self.shown = true; end
	function object:Hide()
		if self.shown and self.scripts.OnHide then self.scripts.OnHide(self); end
		self.shown = false;
	end
	function object:IsShown() return self.shown; end
	function object:SetText(text)
		self.text = text;
		if self.scripts.OnTextChanged then self.scripts.OnTextChanged(self, false); end
	end
	function object:GetText() return self.text; end
	function object:HighlightText() self.highlighted = true; end
	function object:SetFocus() self.focused = true; end
	function object:ClearFocus() self.focused = false; end
	function object:CreateFontString()
		local fontString = NewFrame("FontString");
		table.insert(createdFrames, fontString);
		return fontString;
	end
	return setmetatable(object, { __index = function() return function() end; end });
end
CreateFrame = function(kind, name)
	local object = NewFrame(kind, name);
	table.insert(createdFrames, object);
	frame = frame or object;
	return object;
end
local function fire(event, ...)
	if frame.events[event] then
		frame.scripts.OnEvent(frame, event, ...);
	end
end
UIParent, ChatFontNormal = {}, {};
ScrollingEdit_OnTextChanged = function() end
ScrollingEdit_OnCursorChanged = function() end
ScrollingEdit_OnUpdate = function() end

-- Minimap button libraries.
local minimap = {};
LibStub = function(name)
	if name == "LibDataBroker-1.1" then
		return { NewDataObject = function(_, objectName, object) minimap.dataObject = object; return object; end };
	end
	return {
		Register = function(_, objectName, object, db) minimap.registered, minimap.db = objectName, db; end,
		AddButtonToCompartment = function(_, objectName) minimap.compartment = objectName; end,
		Hide = function() minimap.hidden = true; end,
		Show = function() minimap.hidden = false; end,
	};
end

-- Character ---------------------------------------------------------------------------------------------
local healthValue = 1450;
-- Forever returns first name and surname separately.
UnitName = function(unit) if unit == "pet" then return nil; end return "Catmemes", "Forever"; end
UnitGUID = function() return "Player-1-0ABC"; end
UNKNOWNOBJECT = "Unknown";
GetRealmName = function() return "CAMWOW US1 Realm 1 PvE"; end
UnitLevel = function() return 43; end
UnitEffectiveLevel = function() return 43; end
UnitClass = function() return "Shaman", "SHAMAN", 7; end
UnitRace = function() return "Dwarf", "Dwarf"; end
UnitSex = function() return 3; end
UnitFactionGroup = function() return "Alliance"; end
UnitXP = function() return 41375; end
UnitXPMax = function() return 98500; end
GetXPExhaustion = function() return 12000; end
IsResting = function() return false; end
GetMoney = function() return 171053; end
GetGuildInfo = function() return "our gm beats us", "Initiate", 4; end
GetCurrentTitle = function() return 0; end
UnitHealth = function() return healthValue; end
local healthMaxValue = 1450; -- 0 after the game clears the character on a real logout
UnitHealthMax = function() return healthMaxValue; end
UnitPower = function() return 2100; end
UnitPowerMax = function(_, powerType) return 2100; end
UnitPowerType = function() return 0, "MANA"; end
GetRealZoneText = function() return "Arathi Highlands"; end
GetSubZoneText = function() return "Refuge Pointe"; end
C_Map = {
	GetBestMapForUnit = function() return 1417; end,
	GetMapInfo = function() return { name = "Arathi Highlands" }; end,
	GetPlayerMapPosition = function() return { GetXY = function() return 0.4612, 0.4733; end }; end,
};
GetBindLocation = function() return "Refuge Pointe"; end
UnitIsDeadOrGhost = function() return false; end
UnitExists = function(unit) return unit == "player"; end

-- Stats -------------------------------------------------------------------------------------------------
UnitStat = function(_, index) local values = { 60, 40, 80, 110, 95 }; return values[index] + 10, values[index] + 10, 10, 0; end
UnitArmor = function() return 2000, 2140, 2140, 140; end
UnitResistance = function(_, index) return 0, index * 5, index * 5, 0; end
UnitAttackPower = function() return 150, 20, 0; end
UnitDamage = function() return 60.5, 95.25, nil, nil, 0, 0, 1; end
UnitAttackSpeed = function() return 3.6, nil, 0; end
GetCritChance = function() return 6.123; end
CR_HIT_MELEE, CR_HIT_RANGED, CR_HIT_SPELL, CR_CRIT_SPELL = 6, 7, 8, 11;
GetCombatRatingBonus = function(index) return index == 8 and 1 or 0; end
GetCombatRating = function(index) return index == 8 and 10 or 0; end
GetHitModifier = function() return 1; end
GetMeleeHaste = function() return 0; end
GetExpertise = function() return 0, 0, 0; end
GetArmorPenetration = function() return 0; end
UnitRangedDamage = function() return 0, 0, 0, 0, 0, 1; end
GetSpellBonusDamage = function(school) return school == 4 and 50 or 42; end
GetSpellBonusHealing = function() return 55; end
GetSpellCritChance = function() return 4.5; end
GetSpellHitModifier = function() return 3; end
UnitSpellHaste = function() return 0; end
GetSpellPenetration = function() return 0; end
Enum = {
	PowerType = { Mana = 0 },
	SpellBookSpellBank = { Player = 0 },
	SpellBookItemType = { None = 0, Spell = 1, FutureSpell = 2, PetAction = 3, Flyout = 4 },
	BankType = { Character = 0, Guild = 1, Account = 2 },
	BagIndex = { CharacterBankTab_1 = 6 },
};
GetManaRegen = function() return 4.4, 1.2; end
GetManaRegenFromSpirit = function() return 4.4; end
UnitDefenseSkill = function() return 208, 2; end
GetDodgeChance = function() return 4.2; end
GetParryChance = function() return 0; end
GetBlockChance = function() return 5; end
GetShieldBlock = function() return 24; end
GetUnitSpeed = function() return 0, 7, 7, 4.7; end
BASE_MOVEMENT_SPEED = 7;

-- Items -------------------------------------------------------------------------------------------------
local CONTAINERS;
ITEM_QUALITY0_DESC, ITEM_QUALITY1_DESC, ITEM_QUALITY2_DESC = "Poor", "Common", "Uncommon";
ITEM_MOD_INTELLECT_SHORT, ITEM_MOD_STAMINA_SHORT, RESISTANCE4_NAME = "Intellect", "Stamina", "Frost Resistance";
INVTYPE_HEAD, INVTYPE_CHEST, INVTYPE_WEAPONMAINHAND = "Head", "Chest", "Main Hand";
INVTYPE_FINGER, INVTYPE_2HWEAPON, INVTYPE_HOLDABLE = "Finger", "Two-Hand", "Held In Off-hand";
-- Tooltip strings the addon filters by (read when it loads).
ITEM_SOULBOUND, TRANSMOGRIFIED_HEADER = "Soulbound", "Transmogrified to:";
EQUIPMENT_SETS, DURABILITY_TEMPLATE = "Equipment Sets: %s", "Durability %d / %d";
ITEM_MIN_LEVEL, ARMOR_TEMPLATE, ITEM_LEVEL = "Requires Level %d", "%s Armor", "Item Level %d";
local RED, WHITE, GREEN = { r = 1, g = 0.125, b = 0.125 }, { r = 1, g = 1, b = 1 }, { r = 0, g = 1, b = 0 };
local ITEMS = {
	[9902] = { "Jazeraint Helm of Nature's Wrath", 2, 41, 36, "Armor", "Mail", "INVTYPE_HEAD", 1200 },
	[4120] = { "Robe of Crystal Waters", 2, 40, 35, "Armor", "Cloth", "INVTYPE_CHEST", 900 },
	[2581] = { "Heavy Linen Bandage", 1, 20, 0, "Consumable", "Bandage", "INVTYPE_NON_EQUIP_IGNORE", 10 },
	[5175] = { "Earth Totem", 1, 10, 0, "Miscellaneous", "Reagent", "", 0 },
	[8000] = { "Reward Mace", 2, 45, 40, "Weapon", "One-Handed Maces", "INVTYPE_WEAPONMAINHAND", 2000 },
	[9001] = { "Band of Testing", 2, 42, 38, "Armor", "Miscellaneous", "INVTYPE_FINGER", 500 },
	[9002] = { "Big Staff", 2, 44, 40, "Weapon", "Staves", "INVTYPE_2HWEAPON", 3000 },
	[9003] = { "Test Orb", 2, 30, 25, "Armor", "Miscellaneous", "INVTYPE_HOLDABLE", 300 },
	[9004] = { "Frost Band", 1, 8, 0, "Armor", "Miscellaneous", "INVTYPE_FINGER", 20 },
};
local function itemIDOf(link)
	if type(link) == "number" then return link; end
	return tonumber(string.match(link, "item:(%d+)"));
end
local function linkFor(id) return "|cnIQ2:|Hitem:" .. id .. "::::::::43:1489::11:::::::|h[" .. ITEMS[id][1] .. "]|h|r"; end
INVTYPE_NON_EQUIP_IGNORE = "";
local function IsGear(link) local loc = ITEMS[itemIDOf(link)][7]; return loc ~= "" and loc ~= "INVTYPE_NON_EQUIP_IGNORE"; end
C_Item = {
	GetItemInfoInstant = function(link) return itemIDOf(link); end,
	GetItemInfo = function(link)
		local id = itemIDOf(link);
		local item = ITEMS[id];
		if not item then return nil; end
		return item[1], linkFor(id), item[2], item[3], item[4], item[5], item[6], 1, item[7], 0, item[8];
	end,
	GetDetailedItemLevelInfo = function(link) return ITEMS[itemIDOf(link)][3]; end,
	GetItemStats = function(link)
		-- Forever gives some stats twice, once under a key with no display string.
		if itemIDOf(link) == 9004 then return { RESISTANCE4_NAME = 1, ITEM_MOD_FROST_RESISTANCE_SHORT = 1 }; end
		if IsGear(link) then return { ITEM_MOD_INTELLECT_SHORT = 7, ITEM_MOD_STAMINA_SHORT = 6 }; end return {}; end,
	IsEquippableItem = function(link) return IsGear(link); end,
	GetItemNameByID = function(id) return ITEMS[id] and ITEMS[id][1]; end,
	GetItemSpell = function(link) if itemIDOf(link) == 2581 then return "First Aid", 7928; end end,
	RequestLoadItemDataByID = function() end,
};
CanDualWield = function() return false; end
local EQUIPPED = { [1] = 9902, [5] = 4120, [16] = 8000, [17] = 9003 };
GetInventoryItemLink = function(_, slot) return EQUIPPED[slot] and linkFor(EQUIPPED[slot]); end
GetInventoryItemDurability = function(slot) if EQUIPPED[slot] then return 50, 60; end end
GetInventoryItemBroken = function() return false; end
GetInventoryItemCount = function() return 0; end
local BAG_TOOLTIPS = {
	[8000] = { { leftText = "Reward Mace" }, { leftText = "Main Hand", rightText = "Mace" }, { leftText = "Chance on hit: Zaps the target." },
		{ leftText = "Requires Level 40", leftColor = RED }, { leftText = SECRET } },
	[2581] = { { leftText = "Heavy Linen Bandage" }, { leftText = "Use: Heals 114 damage over 6 |4sec:sec;." } },
};
C_TooltipInfo = {
	GetInventoryItem = function(_, slot)
		if slot ~= 1 then return { lines = { { leftText = ITEMS[EQUIPPED[slot]][1] } } }; end
		return { lines = {
			{ leftText = "Jazeraint Helm of Nature's Wrath" }, { leftText = "Transmogrified to:" }, { leftText = "Veteran Adventurer's Hood" },
			{ leftText = "Soulbound" }, { leftText = "Head", rightText = "Mail" }, { leftText = "190 Armor" },
			{ leftText = "+9 Intellect", leftColor = WHITE }, { leftText = "+3 Agility", leftColor = GREEN },
			{ leftText = "Equip: Increases damage done by Nature spells and effects by up to 24." },
			{ leftText = "Durability 60 / 60" }, { leftText = "Requires Level 36" }, { leftText = "Equipment Sets: Fishing" },
		} };
	end,
	GetBagItem = function(bag, slot)
		local id = CONTAINERS[bag].items[slot][1];
		return { lines = BAG_TOOLTIPS[id] or { { leftText = ITEMS[id][1] } } };
	end,
	GetQuestLogItem = function() return { lines = { { leftText = "Reward Mace" }, { leftText = "Main Hand", rightText = "Mace", rightColor = RED } } }; end,
};
GetWeaponEnchantInfo = function() return true, 1500000, 0, 5, false; end
GetAverageItemLevel = function() return 38.2, 37.9; end
C_EquipmentSet = { GetEquipmentSetIDs = function() return {}; end };

-- Talents: one config, three trees (groups 1-3), five visible nodes ------------------------------------
GetNumSpecGroups = function() return 1; end
C_SpecializationInfo = {
	GetSpecialization = function() return 1; end,
	GetSpecializationInfo = function() return 262, "Elemental", "", 0, "DAMAGER"; end,
	GetActiveSpecGroup = function() return 1; end,
	GetCombatConfigIDForSpecGroup = function(group) return group == 1 and 77 or nil; end,
};
local NODES = {
	[1] = { group = 1, x = 100, y = 100, rank = 5, max = 5, name = "Convection" },
	[2] = { group = 1, x = 200, y = 100, rank = 0, max = 5, name = "Concussion" },
	[3] = { group = 1, x = 100, y = 250, rank = 3, max = 3, name = "Call of Flame" },
	[4] = { group = 2, extraGroup = 99, x = 100, y = 100, rank = 2, max = 5, name = "Ancestral Knowledge" },
	[5] = { group = 3, x = 150, y = 100, rank = 0, max = 5, name = "Improved Healing Wave" },
	[6] = { group = 9, x = 1, y = 1, rank = 0, max = 1, name = "Hidden", hidden = true },
};
C_Traits = {
	GetConfigInfo = function(configID) return { ID = configID, name = "Primary", treeIDs = { 500 } }; end,
	GenerateImportString = function() return "BAAAAAAAAAAA"; end,
	GetTreeCurrencyInfo = function() return { { traitCurrencyID = 1, quantity = 0, maxQuantity = 34, spent = 10 } }; end,
	GetGroupDisplayInfoByTreeID = function() return {
		{ groupID = 2, treeID = 500, orderIndex = 2, displayName = "Enhancement" },
		{ groupID = 1, treeID = 500, orderIndex = 1, displayName = "Elemental" },
		{ groupID = 3, treeID = 500, orderIndex = 3, displayName = "Restoration" },
	}; end,
	GetTreeNodes = function() return { 1, 2, 3, 4, 5, 6 }; end,
	GetNodeInfo = function(_, nodeID)
		local node = NODES[nodeID];
		return {
			ID = nodeID, posX = node.x, posY = node.y, entryIDs = { nodeID * 10 }, currentRank = node.rank,
			ranksPurchased = node.rank, maxRanks = node.max, isVisible = not node.hidden, groupIDs = node.extraGroup and { node.extraGroup, node.group } or { node.group },
			activeEntry = node.rank > 0 and { entryID = nodeID * 10, rank = node.rank } or nil,
			canPurchaseRank = node.rank < node.max,
		};
	end,
	GetEntryInfo = function(_, entryID) return { definitionID = entryID * 10, maxRanks = 5 }; end,
	GetDefinitionInfo = function(definitionID) return { spellID = definitionID }; end,
	GetTraitDescription = function(entryID, rank) return "Description of " .. entryID .. " at rank " .. rank; end,
};
C_Spell = { GetSpellName = function(spellID)
	local node = NODES[spellID / 100];
	if node then return node.name; end
	if spellID == 915 then return "Lightning Bolt"; end
	return "Spell " .. spellID;
end };

-- Spellbook -----------------------------------------------------------------------------------------------
C_SpellBook = {
	GetNumSpellBookSkillLines = function() return 2; end,
	GetSpellBookSkillLineInfo = function(index)
		if index == 1 then return { name = "General", itemIndexOffset = 0, numSpellBookItems = 2 }; end
		return { name = "Elemental Combat", itemIndexOffset = 2, numSpellBookItems = 3 };
	end,
	GetSpellBookItemInfo = function(slot)
		local spells = {
			{ name = "Attack", subName = "", spellID = 6603, itemType = 1 },
			{ name = "Find Treasure", subName = "Racial", spellID = 2481, itemType = 1 },
			{ name = "Lightning Bolt", subName = "Rank 6", spellID = 6041, itemType = 1 },
			{ name = "Lightning Bolt", subName = "Rank 7", spellID = 915, itemType = 1 },
			{ name = "Chain Lightning", subName = "Rank 2", spellID = 930, itemType = 2 },
		};
		return spells[slot];
	end,
};

-- Skills with a collapsed "Professions" header ----------------------------------------------------------
local skillRows = {
	{ name = "Weapon Skills", isHeader = true, isCollapsed = false, children = { { name = "Maces", rank = 200, maxRank = 215, modifier = 0, skillID = 54 } } },
	{ name = "Professions", isHeader = true, isCollapsed = true, children = {
		{ name = "First Aid", rank = 150, maxRank = 225, modifier = 0, skillID = 129 },
		{ name = "Secondary", isHeader = true, isCollapsed = true, children = { { name = "Fishing", rank = 75, maxRank = 150, modifier = 0, skillID = 356 } } },
	} },
};
local function visibleSkills()
	local visible = {};
	local function add(rows)
		for _, row in ipairs(rows) do
			table.insert(visible, row);
			if row.isHeader and not row.isCollapsed then add(row.children); end
		end
	end
	add(skillRows);
	return visible;
end
C_SkillInfo = {
	GetNumSkillLines = function() return #visibleSkills(); end,
	GetSkillLineInfo = function(index) local row = visibleSkills()[index]; return row; end,
	ExpandSkillHeader = function(index) visibleSkills()[index].isCollapsed = false; end,
	CollapseSkillHeader = function(index) visibleSkills()[index].isCollapsed = true; end,
};

-- Reputation ----------------------------------------------------------------------------------------------
local reputationFails = false;
FACTION_STANDING_LABEL4, FACTION_STANDING_LABEL5 = "Neutral", "Friendly";
C_Reputation = {
	GetNumFactions = function() if reputationFails then error("reputation exploded"); end return 3; end,
	GetFactionDataByIndex = function(index)
		local rows = {
			{ name = "Alliance", isHeader = true, isCollapsed = false, factionID = 469 },
			{ name = "Ironforge", reaction = 5, currentStanding = 4500, currentReactionThreshold = 3000, nextReactionThreshold = 9000, factionID = 47 },
			{ name = "Stormwind", reaction = 4, currentStanding = 100, currentReactionThreshold = 0, nextReactionThreshold = 3000, factionID = 72, isWatched = true },
		};
		return rows[index];
	end,
	ExpandFactionHeader = function() end,
	CollapseFactionHeader = function() end,
};

-- Quests --------------------------------------------------------------------------------------------------
C_QuestLog = {
	GetNumQuestLogEntries = function() return 3, 2; end,
	GetInfo = function(index)
		if index == 1 then return { title = "Arathi Highlands", isHeader = true, isCollapsed = false }; end
		if index == 3 then return { title = "Done Deal", questID = 700, level = 40, suggestedGroup = 0, isHeader = false }; end
		return { title = "Hints of a New Plague?", questID = 657, level = 34, suggestedGroup = 0, isHeader = false };
	end,
	IsComplete = function(questID) return questID == 700; end,
	IsFailed = function() return false; end,
	GetQuestObjectives = function() return { { text = "Forsaken Courier slain: 0/1", finished = false, numFulfilled = 0, numRequired = 1 } }; end,
	GetAllCompletedQuestIDs = function() return { 300, 12, 77 }; end,
};
ExpandQuestHeader = function() end
CollapseQuestHeader = function() end
GetQuestLogRewardXP = function() return 3100; end
GetQuestLogRewardMoney = function() return 1500; end
GetNumQuestLogRewards = function() return 0; end
GetNumQuestLogChoices = function() return 1; end
GetQuestLogChoiceInfo = function() return "Reward Mace", 0, 1, 2, true, 8000; end

-- Bags and bank -------------------------------------------------------------------------------------------
CONTAINERS = {
	[0] = { size = 16, name = "Backpack", items = { [1] = { 2581, 8 }, [3] = { 8000, 1 }, [5] = { 9001, 1 }, [6] = { 9002, 1 } } },
	[1] = { size = 8, name = "Linen Bag", items = { [2] = { 5175, 1 } } },
	[6] = { size = 28, name = "Bank Tab", items = { [1] = { 4120, 1 }, [2] = { 9004, 1 } } },
};
C_Container = {
	GetContainerNumSlots = function(bag) return CONTAINERS[bag] and CONTAINERS[bag].size or 0; end,
	GetBagName = function(bag) return CONTAINERS[bag] and CONTAINERS[bag].name; end,
	GetContainerNumFreeSlots = function(bag) return CONTAINERS[bag].size - 2; end,
	GetContainerItemInfo = function(bag, slot)
		local item = CONTAINERS[bag] and CONTAINERS[bag].items[slot];
		if not item then return nil; end
		return { hyperlink = linkFor(item[1]), stackCount = item[2], isBound = false, quality = 1, itemID = item[1] };
	end,
	GetContainerItemQuestInfo = function() return { isQuestItem = false }; end,
};
C_Bank = {
	CanViewBank = function(bankType) if bankType == 2 then error("no account bank"); end return true; end,
	FetchPurchasedBankTabData = function() return { { ID = 6, name = "Tab 1" } }; end,
};

-- Everything else -----------------------------------------------------------------------------------------
C_CurrencyInfo = {
	GetCurrencyListSize = function() return 2; end,
	GetCurrencyListInfo = function(index)
		if index == 1 then return { name = "Misc", isHeader = true }; end
		return { name = "Forever Token", quantity = 10, maxQuantity = 0, currencyID = 3499, isHeader = false };
	end,
};
C_UnitAuras = { GetAuraDataByIndex = function(_, index, filter)
	if filter == "HELPFUL" and index == 1 then
		return { name = "Lightning Shield", spellId = 324, applications = 3, expirationTime = 1300, sourceUnit = "player" };
	end
end };
MAX_TOTEMS = 4;
GetTotemInfo = function(slot) if slot == 1 then return true, "Searing Totem", 990, 55; end return false, ""; end
HasAction = function(slot) return slot == 1 or slot == 2 or slot == 133; end
GetActionInfo = function(slot)
	if slot == 1 then return "spell", 915, ""; end
	if slot == 2 then return "macro", 324, "spell"; end
	return "spell", 66842, "";
end
GetActionText = function(slot) if slot == 2 then return "Shield"; end end
GetNumMacros = function() return 1, 1; end
GetMacroInfo = function(index)
	if index == 1 then return "Mount", 0, "/use Ram"; end
	if index == 121 then return "Shield", 0, "/cast Lightning Shield"; end
end
GetInboxNumItems = function() return 1, 1; end
GetInboxHeaderInfo = function() return 0, 0, "Auction House", "Auction won: Reward Mace", 0, 0, 29.5, true; end
GetInboxItem = function(_, attachment) if attachment == 1 then return "Reward Mace", 8000, 0, 1; end end
ATTACHMENTS_MAX_RECEIVE = 16;
RequestTimePlayed = function() end

-- Load and run --------------------------------------------------------------------------------------------
-- Same files and order as the TOC (the libraries are faked above).
local ns = {};
for _, file in ipairs({ "HeroLedger.lua", "Prompt.lua", "Export.lua", "Window.lua" }) do
	assert(loadfile(ADDON_DIR .. "/" .. file))("HeroLedger", ns);
end
fire("ADDON_LOADED", "HeroLedger");
check("db created", type(HeroLedgerDB) == "table" and type(HeroLedgerDB.characters) == "table");
check("auto-snapshot events registered", frame.events.PLAYER_LEVEL_UP and frame.events.QUEST_TURNED_IN
	and frame.events.LEARNED_SPELL_IN_SKILL_LINE == nil);

fire("PLAYER_ENTERING_WORLD", true, false);
check("login snapshot queued", #timers == 1);
runTimers();

local key = "Catmemes Forever-CAMWOW US1 Realm 1 PvE";
local record = HeroLedgerDB.characters[key];
check("record exists", record ~= nil);
check("lastCharacter", HeroLedgerDB.lastCharacter == key);
check("no section errors", record.errors == nil);
if record.errors then for name, message in pairs(record.errors) do io.stdout:write("  error " .. name .. ": " .. message .. "\n"); end end
check("no api errors", record.apiErrors == nil);
if record.apiErrors then for name, message in pairs(record.apiErrors) do io.stdout:write("  api " .. name .. ": " .. message .. "\n"); end end
check("meta reason login", record.meta.reason == "login");

for _, name in ipairs({ "character", "stats", "gear", "talents", "spells", "skills", "reputation", "quests", "completedQuests", "bags", "currencies", "auras", "actionBars", "macros", "derived" }) do
	check("section " .. name, record[name] ~= nil);
end
check("no pet section", record.pet == nil);

check("level", record.character.level == 43);
check("full name with surname", record.character.name == "Catmemes Forever" and record.character.guid == "Player-1-0ABC");
check("money text", record.character.moneyText == "17g 10s 53c");
check("map x rounded", record.character.map.x == 46.12);
check("spec", record.character.spec.name == "Elemental");
check("intellect", record.stats.primary.Intellect.value == 120 and record.stats.primary.Intellect.base == 110);
check("spell damage per school differs", type(record.stats.spell.bonusDamage) == "table" and record.stats.spell.bonusDamage.Nature == 50);
check("spell crit collapsed", record.stats.spell.crit == 4.5);
check("spell hit", record.stats.spell.hit == 4);
check("mp5", record.stats.spell.mp5.notCasting == 22);
check("melee dps", record.stats.melee.mainHand.dps == 21.63);
check("no ranged for totem slot", record.stats.ranged == nil);
check("combat rating found", record.stats.combatRatings and record.stats.combatRatings.HIT_SPELL.rating == 10);

check("19 gear slots", #record.gear.slots == 19);
check("head item", record.gear.slots[1].name == "Jazeraint Helm of Nature's Wrath" and record.gear.slots[1].quality == "Uncommon");
check("head stats", record.gear.slots[1].stats.Intellect == 7);
local headTooltip = record.gear.slots[1].tooltip;
check("head tooltip keeps only what the record lacks", #headTooltip == 2 and headTooltip[1] == "+3 Agility"
	and headTooltip[2] == "Equip: Increases damage done by Nature spells and effects by up to 24.");
check("no item links saved", record.gear.slots[1].link == nil and record.gear.slots[1].id == 9902);
check("empty neck", record.gear.slots[2].empty == true and record.gear.slots[2].slot == "Neck");
check("durability", record.gear.slots[1].durability == "50/60");
check("weapon enchant minutes", record.gear.mainHandEnchant.minutesLeft == 25);

local group = record.talents.specGroups[1];
check("talent group", group and group.active == true and group.importString == "BAAAAAAAAAAA");
check("three trees in order", #group.trees == 3 and group.trees[1].name == "Elemental" and group.trees[3].name == "Restoration");
check("elemental points", group.trees[1].pointsSpent == 8);
check("elemental tiers", group.trees[1].talents[1].name == "Convection" and group.trees[1].talents[2].name == "Concussion" and group.trees[1].talents[3].tier == 2);
check("talent columns across the whole tree", group.trees[1].talents[2].column == 3 and group.trees[1].talents[2].x == nil and group.trees[3].talents[1].column == 2);
check("node in several groups lands in its tree", group.trees[2].talents[1].name == "Ancestral Knowledge" and group.trees[2].pointsSpent == 2);
check("defense skill from UnitDefenseSkill", record.stats.defense.skill == 210);
check("no blank equip slot", record.bags.containers[1].items[1].equipSlot == nil);
check("talent description", group.trees[1].talents[1].description == "Description of 10 at rank 5");
check("unlearned talent description at rank 1", group.trees[1].talents[2].description == "Description of 20 at rank 1");
check("hidden node skipped", group.other == nil);
check("points", group.points[1].max == 34);

check("spell ranks collapse to the highest", #record.spells == 2 and #record.spells[2].spells == 2
	and record.spells[2].spells[1].rank == 7 and record.spells[2].spells[1].spellID == 915);
check("non-rank subtext kept as note", record.spells[1].spells[2].note == "Racial" and record.spells[1].spells[2].rank == nil);
check("future spell kind", record.spells[2].spells[2].kind == "FutureSpell" and record.spells[2].spells[1].kind == nil);

check("skills include collapsed profession", #record.skills == 3 and record.skills[2].name == "First Aid" and record.skills[2].category == "Professions");
check("skills include nested collapsed header", record.skills[3].name == "Fishing" and record.skills[3].category == "Secondary");
check("professions header collapsed again", skillRows[2].isCollapsed == true);
check("nested header collapsed again", skillRows[2].children[2].isCollapsed == true);

check("reputation", #record.reputation == 2 and record.reputation[1].progress == "1500/6000" and record.reputation[1].standing == "Friendly" and record.reputation[1].group == "Alliance");

local quest = record.quests[1];
check("quest", quest and quest.id == 657 and quest.zone == "Arathi Highlands" and quest.objectives[1].need == 1);
check("quest rewards", quest.rewards.xp == 3100 and quest.rewards.money == "0g 15s 0c");
local choice = quest.rewards.chooseOne[1];
check("quest choice is detailed", choice.name == "Reward Mace" and choice.stats.Intellect == 7);
check("quest reward red line is a failed requirement", choice.cannotUse and choice.cannotUse[1] == "Mace" and choice.tooltip == nil);
check("quest reward compared with the same item equipped", choice.vsEquipped[1].slot == "Main Hand"
	and choice.vsEquipped[1].equipped == "Reward Mace" and next(choice.vsEquipped[1].change) == nil);
check("completed sorted", record.completedQuests.count == 3 and record.completedQuests.questIDs[1] == 12);

check("bags", #record.bags.containers == 2 and record.bags.totalSlots == 24);
local backpack = record.bags.containers[1];
check("stack count", backpack.items[1].count == 8 and backpack.items[1].stats == nil);
local mace, ring, staff = backpack.items[2], backpack.items[3], backpack.items[4];
check("equippable bag item detailed", mace.stats ~= nil and #mace.tooltip == 1 and mace.tooltip[1] == "Chance on hit: Zaps the target.");
check("red requirement captured", mace.cannotUse and mace.cannotUse[1] == "Requires Level 40" and #mace.cannotUse == 1);
check("use item gets its tooltip", backpack.items[1].tooltip and backpack.items[1].tooltip[1]:find("^Use: Heals 114") ~= nil);
check("ring compares against both finger slots", #ring.vsEquipped == 2 and ring.vsEquipped[1].slot == "Finger 1"
	and ring.vsEquipped[2].slot == "Finger 2" and ring.vsEquipped[1].equipped == "empty" and ring.vsEquipped[1].change.Intellect == 7);
check("two-hander compares against main hand + off hand", #staff.vsEquipped == 1 and staff.vsEquipped[1].equipped == "Reward Mace + Test Orb"
	and staff.vsEquipped[1].change.Intellect == -7 and staff.vsEquipped[1].change.Stamina == -6);
local derived = record.derived;
check("xp derived", derived.xp.remaining == 57125 and derived.xp.percentOfLevel == 42.01 and derived.xp.fromFinishedQuests == 3100);
check("ready quests listed", derived.questsReadyToTurnIn and derived.questsReadyToTurnIn[1] == "Done Deal" and derived.failedQuests == nil);
check("lowest item level slot", derived.gear.lowestItemLevel[1] == "Off Hand: Test Orb (item level 30)" and #derived.gear.lowestItemLevel == 3);
check("empty slots without shirt and tabard", #derived.gear.emptySlots == 13);

check("currency", #record.currencies == 1 and record.currencies[1].amount == 10);
check("aura", record.auras.buffs[1].stacks == 3 and record.auras.buffs[1].secondsLeft == 300);
check("totem", record.auras.totems[1].name == "Searing Totem" and record.auras.totems[1].secondsLeft == 45);
check("action bar spell", record.actionBars[1].name == "Lightning Bolt");
check("action bar macro label", record.actionBars[2].label == "Shield");
check("macros", #record.macros == 2 and record.macros[2].scope == "character");

-- Manual snapshot reports.
printed = {};
SlashCmdList.HEROLEDGER("");
check("manual snapshot message", printed[1] and printed[1]:find("snapshot taken %(16 sections%)") ~= nil);
check("manual reason", record.meta.reason == "manual");

-- A failing section keeps its old contents and reports it.
reputationFails = true;
SlashCmdList.HEROLEDGER("");
check("reputation error recorded", record.errors and record.errors.reputation and record.errors.reputation:find("kept the previous") ~= nil);
check("reputation kept", record.reputation and #record.reputation == 2);
reputationFails = false;
SlashCmdList.HEROLEDGER("");
check("error cleared after success", record.errors == nil);

-- Secret values are dropped, not saved or compared.
healthValue = SECRET;
SlashCmdList.HEROLEDGER("");
check("secret health dropped", record.character.health == nil and record.errors == nil);
healthValue = 1450;

-- In combat a manual snapshot waits for combat to end.
inCombat = true;
printed = {};
SlashCmdList.HEROLEDGER("");
check("combat defers", printed[1] and printed[1]:find("in combat") ~= nil and record.meta.reason == "manual");
inCombat = false;
printed = {};
fire("PLAYER_REGEN_ENABLED");
check("deferred snapshot ran", printed[1] and printed[1]:find("snapshot taken") ~= nil);

-- Bank, mail and played time.
fire("BANKFRAME_OPENED");
runTimers();
check("bank scanned", record.bank and #record.bank.tabs == 1 and record.bank.tabs[1].name == "Tab 1" and record.bank.tabs[1].items[1].name == "Robe of Crystal Waters" and record.bank.date ~= nil);
check("bank api error kept", record.bank.apiErrors and record.bank.apiErrors["C_Bank.CanViewBank"] ~= nil);
check("bank item compared", record.bank.tabs[1].items[1].vsEquipped[1].equipped == "Robe of Crystal Waters" and next(record.bank.tabs[1].items[1].vsEquipped[1].change) == nil);
check("duplicate stat key dropped", record.bank.tabs[1].items[2].stats["Frost Resistance"] == 1
	and record.bank.tabs[1].items[2].stats["Frost Resistance Short"] == nil and record.bank.tabs[1].items[2].stats.ITEM_MOD_FROST_RESISTANCE_SHORT == nil);
fire("BANKFRAME_CLOSED");
fire("BAG_UPDATE_DELAYED");
fire("PLAYER_LEVEL_UP");
check("one auto snapshot queued, no bank scan when closed", #timers == 1);
runTimers();
check("auto snapshot ran", record.meta.reason == "update");
fire("MAIL_INBOX_UPDATE");
check("mail", record.mail and record.mail.letters[1].items[1].name == "Reward Mace" and record.mail.letters[1].daysLeft == 29.5);
fire("TIME_PLAYED_MSG", 360000, 7200);
check("played", record.played.totalHours == 100 and record.played.thisLevelHours == 2);

-- Logout in combat refreshes only the basics; out of combat it's a full snapshot.
inCombat = true;
fire("PLAYER_LOGOUT");
check("combat logout partial", record.meta.partial == true and record.meta.reason == "logout in combat" and record.stats ~= nil);
inCombat = false;
fire("PLAYER_LOGOUT");
check("logout full", record.meta.reason == "logout" and record.meta.partial == nil);

-- A real logout can clear the character before PLAYER_LOGOUT: that snapshot must not replace good data.
SlashCmdList.HEROLEDGER("");
healthMaxValue = 0;
fire("PLAYER_LOGOUT");
check("cleared character not snapshotted", record.meta.reason == "manual" and record.stats.primary.Intellect.value == 120);
printed = {};
SlashCmdList.HEROLEDGER("");
check("manual snapshot says the character isn't loaded", printed[1] and printed[1]:find("isn't fully loaded") ~= nil);
local strays = 0;
for key in pairs(HeroLedgerDB.characters) do if key ~= "Catmemes Forever-CAMWOW US1 Realm 1 PvE" then strays = strays + 1; end end
check("no stray character records", strays == 0);
healthMaxValue = 1450;

printed = {};
SlashCmdList.HEROLEDGER("status");
check("status prints", printed[1] and printed[1]:find("last snapshot") ~= nil and #printed == 4);

-- The export document ------------------------------------------------------------------------------------
local document = ns.BuildExport(record);
local function has(text) return document:find(text, 1, true) ~= nil; end
check("export has no pipe characters", not has("|"));
check("export has no carriage returns", not has("\r"));
check("export title", document:find("^# HeroLedger export: Catmemes Forever, level 43 Dwarf Shaman %(WoW Forever%)") ~= nil);
check("export names the TOC's version", has(" by HeroLedger 1.2.3-dev, game build "));
for _, heading in ipairs({ "## Instructions for the AI", "### The game", "### How to analyze", "### How to answer",
	"## How to read the data below", "# Character data", "## Character", "## Stats", "## Equipped gear", "## Talents",
	"## Spells known", "## Skills", "## Quest log", "## Bags", "## Bank (as of", "## Mail", "## Reputation", "# End of data" }) do
	check("export heading " .. heading, has("\n" .. heading));
end
check("export xp line", has("- XP: 41,375 of 98,500 (42.01%), 57,125 still needed for level 44"));
check("export ready quest listed first", has("- Done Deal (level 40, Arathi Highlands): READY TO HAND IN")
	and document:find("Done Deal", 1, true) < document:find("Hints of a New Plague", 1, true));
check("export failed requirement", has("  - CAN'T USE: Requires Level 40"));
check("export same-stats comparison", has("- vs Main Hand (Reward Mace): same stats"));
check("export ring comparison", has("- vs Finger 1 (empty): +7 Intellect, +6 Stamina"));
check("export two-hander comparison", has("- vs Main Hand (Reward Mace + Test Orb): -7 Intellect, -6 Stamina"));
check("export equipped tooltip line", has("  - Equip: Increases damage done by Nature spells and effects by up to 24."));
check("export empty slot", has("- Neck: empty"));
check("export talent line", has("- Tier 1, column 1: Convection 5/5. Description of 10 at rank 5"));
check("export talent can learn", has("Concussion 0/5 (can learn)"));
check("export spells one rank each", has("Lightning Bolt 7") and not has("Lightning Bolt 6") and has("Find Treasure (Racial)"));
check("export use item text, plural code resolved", has("  - Use: Heals 114 damage over 6 sec."));
check("export prompt included", has("You are an experienced World of Warcraft coach"));
check("export size", #document > 3000 and #document < 60000);
local broken = {};
for key, value in pairs(record) do broken[key] = value; end
broken.stats = 5;
local brokenDocument = ns.BuildExport(broken);
check("a broken section costs only that section", brokenDocument:find("couldn't write one section here", 1, true) ~= nil
	and brokenDocument:find("## Equipped gear", 1, true) ~= nil);

-- Minimap button and export window -------------------------------------------------------------------------
check("minimap button registered", minimap.registered == "HeroLedger" and minimap.compartment == "HeroLedger" and minimap.db == HeroLedgerDB.minimap);
local tooltipLines = {};
minimap.dataObject.OnTooltipShow({ AddLine = function(_, text) table.insert(tooltipLines, text); end });
check("minimap tooltip", #tooltipLines == 4);
minimap.dataObject.OnClick(nil, "LeftButton");
local window, editBox, sizeLabel;
for _, object in ipairs(createdFrames) do
	if object.name == "HeroLedgerExportFrame" then window = object; end
	if object.kind == "EditBox" then editBox = object; end
	if object.kind == "FontString" and tostring(object.text):find("tokens") then sizeLabel = object; end
end
check("window opened with the export selected", window and window.shown and editBox.text:find("^# HeroLedger export") ~= nil
	and editBox.highlighted and editBox.focused);
check("window took a fresh snapshot", record.meta.reason == "export");
check("window shows the size", sizeLabel and sizeLabel.text:find("KB, about") ~= nil);
editBox.text = "typed over";
editBox.scripts.OnTextChanged(editBox, true);
check("typing puts the text back", editBox.text:find("^# HeroLedger export") ~= nil);
check("close button skips HideUIPanel", window.onCloseCallback() == false and not window.shown and not editBox.focused);
SlashCmdList.HEROLEDGER("export");
check("slash opens the window", window.shown);
editBox.scripts.OnEscapePressed(editBox);
check("escape closes it", not window.shown);
inCombat = true;
SlashCmdList.HEROLEDGER("export");
check("in combat it shows the last snapshot", window.shown and record.meta.reason == "export" and sizeLabel.text:find("In combat") ~= nil);
window:Hide();
inCombat = false;
printed = {};
minimap.dataObject.OnClick(nil, "RightButton");
check("right-click takes a snapshot", printed[1] and printed[1]:find("snapshot taken") ~= nil);
SlashCmdList.HEROLEDGER("minimap");
check("minimap button hides", minimap.hidden == true and HeroLedgerDB.minimap.hide == true);
SlashCmdList.HEROLEDGER("minimap");
check("minimap button shows again", minimap.hidden == false and not HeroLedgerDB.minimap.hide);

-- Dump the record so it can be eyeballed.
local function dump(value, indent, out)
	indent = indent or "";
	if type(value) ~= "table" then
		return tostring(value);
	end
	local keys = {};
	for k in pairs(value) do table.insert(keys, k); end
	table.sort(keys, function(a, b) return tostring(a) < tostring(b); end);
	local parts = {};
	for _, k in ipairs(keys) do
		table.insert(parts, indent .. "  " .. tostring(k) .. " = " .. dump(value[k], indent .. "  "));
	end
	return "{\n" .. table.concat(parts, "\n") .. "\n" .. indent .. "}";
end
if arg[2] then
	local out = io.open(arg[2], "w");
	out:write(dump(record));
	out:close();
	out = io.open(arg[2] .. ".md", "w");
	out:write(document);
	out:close();
end

io.stdout:write(string.format("%d passed, %d failed\n", passed, failed));
if failed > 0 then os.exit(1); end
