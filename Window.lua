-- HeroLedger window
-- A minimap button (also in the minimap's addon compartment) that opens one window holding the export:
-- the instructions for the AI and the character data as a Markdown document, already selected so Ctrl+C
-- copies it. The text box is read-only: typing just puts the text back.
-- Mouse and keyboard only. The window isn't registered with the gamepad UI (FrameControlsManager,
-- SmartNavigation) and sets none of the fields that UI reads, so it can't taint it; the template's
-- close button would call HideUIPanel, so onCloseCallback hides the window instead.
-- Loaded last, so an error here can't stop the snapshots.

local ADDON_NAME, ns = ...;

local ICON = "Interface\\Icons\\INV_Misc_Book_09";
local WIDTH, HEIGHT = 720, 560;
local BYTES_PER_TOKEN = 4; -- rough rule for English text

local window, editBox, scrollFrame, sizeText;
local exportText = "";

-- 31000 -> "31,000"
local function Thousands(value)
	local text = string.format("%d", value);
	text = string.reverse((string.gsub(string.reverse(text), "(%d%d%d)", "%1,")));
	return (string.gsub(text, "^,", ""));
end

local function Refresh()
	local inCombat = InCombatLockdown();
	local record = ns.FreshRecord();
	if record then
		exportText = ns.BuildExport(record);
	else
		exportText = "No snapshot yet. Close this window and try again in a few seconds.";
	end
	editBox:SetText(exportText);
	local note = string.format("%s KB, about %s tokens. Fits the free versions of the big AIs.",
		Thousands(math.ceil(#exportText / 1024)), Thousands(math.floor(#exportText / BYTES_PER_TOKEN / 100) * 100));
	if inCombat and record and record.meta then
		note = note .. " In combat: this is the snapshot from " .. tostring(record.meta.date) .. ".";
	end
	sizeText:SetText(note);
	editBox:SetCursorPosition(0);
	editBox:HighlightText();
	editBox:SetFocus();
	scrollFrame:SetVerticalScroll(0);
end

local function SelectAll()
	editBox:SetFocus();
	editBox:HighlightText();
end

local function AddButton(text, width, onClick)
	local button = CreateFrame("Button", nil, window, "UIPanelButtonTemplate");
	button:SetSize(width, 24);
	button:SetText(text);
	button:SetScript("OnClick", onClick);
	return button;
end

local function CreateWindow()
	window = CreateFrame("Frame", "HeroLedgerExportFrame", UIParent, "BasicFrameTemplateWithInset");
	window:SetSize(WIDTH, HEIGHT);
	window:SetPoint("CENTER");
	window:SetFrameStrata("DIALOG");
	window:SetToplevel(true);
	window:SetMovable(true);
	window:SetClampedToScreen(true);
	window:EnableMouse(true);
	window:RegisterForDrag("LeftButton");
	window:SetScript("OnDragStart", window.StartMoving);
	window:SetScript("OnDragStop", window.StopMovingOrSizing);
	window:Hide();
	window.onCloseCallback = function()
		window:Hide();
		return false;
	end;

	local title = window:CreateFontString(nil, "OVERLAY", "GameFontHighlight");
	title:SetPoint("TOP", 0, -5);
	title:SetText("HeroLedger: export for your AI");

	local intro = window:CreateFontString(nil, "OVERLAY", "GameFontHighlight");
	intro:SetPoint("TOPLEFT", 16, -34);
	intro:SetPoint("TOPRIGHT", -16, -34);
	intro:SetJustifyH("LEFT");
	intro:SetText("Press Ctrl+C to copy everything below and paste it into ChatGPT, Claude, Gemini or any AI. Then write something like:\n"
		.. "|cffffd100Follow the instructions at the top of what I pasted. My goals: ...|r");

	scrollFrame = CreateFrame("ScrollFrame", "HeroLedgerExportScroll", window, "UIPanelScrollFrameTemplate");
	scrollFrame:SetPoint("TOPLEFT", 16, -82);
	scrollFrame:SetPoint("BOTTOMRIGHT", -36, 46);

	editBox = CreateFrame("EditBox", nil, scrollFrame);
	editBox:SetMultiLine(true);
	editBox:SetAutoFocus(false);
	editBox:SetMaxLetters(0);
	editBox:SetMaxBytes(0);
	editBox:SetFontObject(ChatFontNormal);
	editBox:SetWidth(WIDTH - 60);
	editBox:SetScript("OnEscapePressed", function() window:Hide(); end);
	editBox:SetScript("OnEditFocusGained", function(self) self:HighlightText(); end);
	editBox:SetScript("OnTextChanged", function(self, userInput)
		if userInput then
			self:SetText(exportText);
			self:HighlightText();
		end
		ScrollingEdit_OnTextChanged(self, scrollFrame);
	end);
	editBox:SetScript("OnCursorChanged", ScrollingEdit_OnCursorChanged);
	editBox:SetScript("OnUpdate", function(self, elapsed) ScrollingEdit_OnUpdate(self, elapsed, scrollFrame); end);
	scrollFrame:SetScrollChild(editBox);

	sizeText = window:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall");
	sizeText:SetPoint("BOTTOMLEFT", 18, 20);
	sizeText:SetPoint("RIGHT", window, "RIGHT", -300, 0);
	sizeText:SetJustifyH("LEFT");

	local close = AddButton("Close", 90, function() window:Hide(); end);
	close:SetPoint("BOTTOMRIGHT", -14, 12);
	local refresh = AddButton("Refresh", 90, Refresh);
	refresh:SetPoint("RIGHT", close, "LEFT", -6, 0);
	local selectAll = AddButton("Select all", 90, SelectAll);
	selectAll:SetPoint("RIGHT", refresh, "LEFT", -6, 0);

	-- A focused text box takes every key, movement included.
	window:SetScript("OnHide", function() editBox:ClearFocus(); end);
end

function ns.ToggleExport()
	if not window then
		CreateWindow();
	end
	if window:IsShown() then
		window:Hide();
	else
		window:Show();
		Refresh();
	end
end

-- Minimap button ------------------------------------------------------------------------------------------

local function SetupMinimapButton()
	local LDB = LibStub and LibStub("LibDataBroker-1.1", true);
	local LibDBIcon = LibStub and LibStub("LibDBIcon-1.0", true);
	if not LDB or not LibDBIcon then
		return;
	end
	HeroLedgerDB.minimap = HeroLedgerDB.minimap or {};
	local dataObject = LDB:NewDataObject(ADDON_NAME, {
		type = "launcher",
		text = ADDON_NAME,
		icon = ICON,
		OnClick = function(_, mouseButton)
			if mouseButton == "RightButton" then
				ns.TakeSnapshot("manual", true);
			else
				ns.ToggleExport();
			end
		end,
		OnTooltipShow = function(tooltip)
			tooltip:AddLine(ADDON_NAME);
			tooltip:AddLine("|cffffd100Left-click|r to export for your AI (copy with Ctrl+C)", 1, 1, 1);
			tooltip:AddLine("|cffffd100Right-click|r to take a snapshot now", 1, 1, 1);
			tooltip:AddLine("|cffffd100Drag|r to move this button", 1, 1, 1);
		end,
	});
	LibDBIcon:Register(ADDON_NAME, dataObject, HeroLedgerDB.minimap);
	LibDBIcon:AddButtonToCompartment(ADDON_NAME);

	function ns.ToggleMinimapButton()
		HeroLedgerDB.minimap.hide = not HeroLedgerDB.minimap.hide;
		if HeroLedgerDB.minimap.hide then
			LibDBIcon:Hide(ADDON_NAME);
			ns.Print("minimap button hidden. /heroledger minimap shows it again; it's also in the addon list on the minimap.");
		else
			LibDBIcon:Show(ADDON_NAME);
		end
	end
end

table.insert(ns.readyCallbacks, SetupMinimapButton);
