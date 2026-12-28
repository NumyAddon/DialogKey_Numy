--- @class DialogKeyNS: NumyConfigNS
local ns = select(2, ...);

local Config = ns.Config;

--- @class DialogKeyConfig
local DialogKeyConfig = {};
ns.DialogKeyConfig = DialogKeyConfig;

local CROSS_ATLAS = C_Texture.GetAtlasInfo("Radial_Wheel_Icon_Close") and "Radial_Wheel_Icon_Close" or "XMarksTheSpot";
local KEYBIND_VALUE_ALL = "all";
local KEYBIND_VALUE_NONE = "none";

--- @enum DialogKeyKeybindAction
ns.KeybindAction = {
    Gossip = "gossip",
    Quests = "quests",
    PlayerChoice = "playerChoice",
    AcceptInvite = "acceptInvite",
    AcceptInstanceLock = "acceptInstanceLock",
    AcceptAbandonVote = "acceptAbandonVote",
    AcceptVoteKick = "acceptVoteKick",
    AcceptSummon = "acceptSummon",
    AcceptDuel = "acceptDuel",
    AcceptRevive = "acceptRevive",
    UseSoulstoneRez = "useSoulstoneRez",
    ReleaseSpirit = "releaseSpirit",
    OtherPopups = "otherPopups",
    PostAuctions = "postAuctions",
    CraftingOrders = "craftingOrders",
};
local KeybindAction = ns.KeybindAction;

--- @class DialogKeyKeybind
--- @field id number
--- @field key string?

--- @alias DialogKeyKeybindIDs table<number, true> # [keybindID] = true
--- @alias DialogKeyKeybindSelection table<number|"all", true> # [keybindID] = true; all = every keybind; empty = no keybind

--- @class DialogKeyDB
DialogKeyConfig.defaultOptions = {
    --- @type DialogKeyKeybind[]
    keybinds = {
        { id = 1, key = "SPACE" },
    },
    nextKeybindID = 2,
    --- @type table<DialogKeyKeybindAction, DialogKeyKeybindSelection>
    keybindActions = {
        [KeybindAction.Gossip] = { all = true },
        [KeybindAction.Quests] = { all = true },
        [KeybindAction.PlayerChoice] = { all = true },
        [KeybindAction.AcceptInvite] = {},
        [KeybindAction.AcceptInstanceLock] = { all = true },
        [KeybindAction.AcceptAbandonVote] = {},
        [KeybindAction.AcceptVoteKick] = {},
        [KeybindAction.AcceptSummon] = {},
        [KeybindAction.AcceptDuel] = {},
        [KeybindAction.AcceptRevive] = {},
        [KeybindAction.UseSoulstoneRez] = { all = true },
        [KeybindAction.ReleaseSpirit] = {},
        [KeybindAction.OtherPopups] = { all = true },
        [KeybindAction.PostAuctions] = {},
        [KeybindAction.CraftingOrders] = { all = true },
    },
    --- @type table<string, number> # [frameName] = priority
    customFrames = {},
    --- @type table<string, DialogKeyKeybindSelection> # [frameName]; frames without an entry use all keybinds
    customFrameKeybinds = {},
    --- @type table<string, DialogKeyKeybindSelection> # [text or popup name]
    customPopups = {},
    -- number options
    treatNumpadAsNumbers = true,
    numKeysForGossip = true,
    numKeysForQuestRewards = true,
    numKeysForPlayerChoice = true,
    handleSpecFrame = true,
    ignoreInProgressQuests = true,
    -- general options
    ignoreDisabledButtons = false,
    ignoreWithModifier = false,
    showGlow = true,
};

--- @param db DialogKeyDB
function DialogKeyConfig:Init(db)
    self.db = db;

    self:MigrateLegacyOptions(db);
    for k, v in pairs(self.defaultOptions) do
        if db[k] == nil then
            db[k] = (type(v) == "table") and CopyTable(v) or v;
        end
    end
    for k, v in pairs(self.defaultOptions.keybindActions) do
        if db.keybindActions[k] == nil then db.keybindActions[k] = CopyTable(v); end
    end

    self:GuardAgainstGaps();

    Config:Init("DialogKey - Numy Edition", "DialogKey_Numy", db, self.defaultOptions);

    local hasPlayerChoice = C_AddOns.DoesAddOnExist("Blizzard_PlayerChoice");
    local isMainline = WOW_PROJECT_ID == WOW_PROJECT_MAINLINE;

    local keybinds = self:MakeSection(KEY_BINDINGS, "Your keybinds; the other sections have a dropdown to pick which of them can click each option");
    do
        keybinds:MakeText("The other sections have a dropdown to pick which of these keybinds can click each option.");
        keybinds:MakeList(function() return db.keybinds; end, function(getKeybind, index, keybind)
            Config:MakeKeybinding(("Keybind %d"):format(index), "key", "The key that clicks the options this keybind is picked for", nil, keybind, {
                {
                    atlas = CROSS_ATLAS,
                    tooltip = "Remove this keybind",
                    onClick = function()
                        local current = getKeybind();
                        if current then self:RemoveKeybind(current.id); end
                    end,
                },
            });
        end);
        keybinds:MakeButton("Add Keybind", function() self:AddKeybind(); end, "Add a keybind, then pick what it can click in the other sections");
    end

    local general = self:MakeSection("General", "Basic Options for personal preferences");
    do
        general:MakeCheckbox("Enable Glow", "showGlow", "Show the glow effect when DialogKey clicks a button");
        general:MakeCheckbox("Ignore DialogKey with Modifiers", "ignoreWithModifier", "Disable DialogKey while any modifier key is held (Shift, Alt, Ctrl), except for keybinds that include the held modifiers");
        general:MakeCheckbox("Ignore Disabled Buttons", "ignoreDisabledButtons", "Don't allow DialogKey to click on disabled (greyed out) buttons");
    end

    local numberKeys = self:MakeSection("Number Keys", "Use the number keys (1 -> 0) to pick between options");
    do
        numberKeys:MakeCheckbox("Treat Numpad keys as Number keys", "treatNumpadAsNumbers", "Allow using Numpad keys (Numpad 1 -> Numpad 0) as alternatives to the number keys (1 -> 0)");
        numberKeys:MakeCheckbox("Number keys for Gossip", "numKeysForGossip", "Use the number keys (1 -> 0) to select Gossip options or Quests from an NPC dialog window");
        numberKeys:MakeCheckbox("Number keys for Quest Rewards", "numKeysForQuestRewards", "Use the number keys (1 -> 0) to select Quest rewards when multiple are available");
        if hasPlayerChoice then
            numberKeys:MakeCheckbox("Number keys for Player Choice", "numKeysForPlayerChoice", "Use the number keys (1 -> 0) to select Player Choices");
        end
        if isMainline then
            numberKeys:MakeCheckbox(SPECIALIZATION, "handleSpecFrame", "Use the number keys (1 -> 4) to select a specialization while the specialization tab is open");
        end
    end

    local windows = self:MakeSection("Quests & Gossip & Other Windows", "NPC dialogs, quests, player choices, and more");
    do
        self:MakeKeybindAction(windows, KeybindAction.Gossip, "Gossip", "Select the first Gossip option or Quest from an NPC dialog window");
        self:MakeKeybindAction(windows, KeybindAction.Quests, "Accept & Complete Quests", "Accept, continue and complete quests, and take the selected quest reward");
        if hasPlayerChoice then
            self:MakeKeybindAction(windows, KeybindAction.PlayerChoice, "Player Choice", "Select the first Player Choice option");
        end
        windows:MakeCheckbox("Ignore In-Progress Quests", "ignoreInProgressQuests", "Gossip options for in-progress quests are ignored, and only completed or unaccepted quests are clicked");
        self:MakeKeybindAction(windows, KeybindAction.PostAuctions, "Post Auctions", "Post Auctions");
        if isMainline then
            self:MakeKeybindAction(windows, KeybindAction.CraftingOrders, "Crafting Orders", "Handle Crafting Orders: Start them, Craft them, Complete them");
        end
    end

    local popups = self:MakeSection("Popups", "Popup dialogs, and which keybinds can accept them");
    do
        self:MakeKeybindAction(popups, KeybindAction.AcceptInvite, "Accept Group Invites", "Accept Raid/Party Invitations");
        self:MakeKeybindAction(popups, KeybindAction.AcceptInstanceLock, "Accept Instance Lockouts", "Accept/\"save\" Instance Lockouts");
        self:MakeKeybindAction(popups, KeybindAction.AcceptAbandonVote, "Accept M+ Abandon Key Votes", "Vote to abandon a m+ key");
        self:MakeKeybindAction(popups, KeybindAction.AcceptVoteKick, "Accept Vote Kicks", "Vote in Vote Kicks");
        self:MakeKeybindAction(popups, KeybindAction.AcceptSummon, "Accept Summons", "Accept Summon Requests");
        self:MakeKeybindAction(popups, KeybindAction.AcceptDuel, "Accept Duels", "Accept Duel Requests");
        self:MakeKeybindAction(popups, KeybindAction.AcceptRevive, "Accept Revives", "Accept Resurrections");
        self:MakeKeybindAction(
            popups,
            KeybindAction.UseSoulstoneRez,
            "Use Class-specific Revive",
            "Use Soulstone/Reincarnation/etc. resurrection option when one is available and a normal/battle resurrection is not\n\nThis option |cffff0000ignores|r the |cffffd100Release Spirit|r option!"
        );
        self:MakeKeybindAction(popups, KeybindAction.ReleaseSpirit, "Release Spirit", "Release Spirit after dying");
        self:MakeKeybindAction(popups, KeybindAction.OtherPopups, "Other Popups", "All other popups, unless they're in the custom popup list below");

        popups:MakeHeader("Custom Popup List");
        popups:MakeText([[
Here you can pick which keybinds can click specific popups. This overrides the options above, except "Use Class-specific Revive". A few popups are never clicked, for safety.
Simply add (part of) the text that appears in the popup, and pick its keybinds.
Alternatively, you can add the technical name of the popup, which you can find with /dump StaticPopup1.which while the popup is open.]]);
        popups:MakeSubmitInput("Add a popup text", function(text) self:AddCustomPopup(text); end, "Add (part of) a popup's text, or its technical name");
        local noPopupsText = popups:MakeText(" * No popups are currently in the list *");
        noPopupsText:AddShownPredicate(function() return next(db.customPopups) == nil; end);
        popups:MakeList(function() return self:GetCustomPopupTexts(); end, function(getText)
            self:MakeKeybindSelection(
                popups,
                function() return getText() or ""; end,
                nil,
                function()
                    local text = getText();

                    return text and db.customPopups[text];
                end,
                function(selection)
                    local text = getText();
                    if text then db.customPopups[text] = selection; end
                end,
                function()
                    local text = getText();
                    if text then self:RemoveCustomPopup(text); end
                end
            );
        end);
    end

    local watchlist = self:MakeSection("Custom Watchlist", "List of custom buttons for DialogKey to attempt to click");
    do
        local WATCHLIST_BUTTON_KEYBINDS = 1;
        local WATCHLIST_BUTTON_FIND = 2;
        local WATCHLIST_BUTTON_MOVE_UP = 3;
        local WATCHLIST_BUTTON_MOVE_DOWN = 4;
        local WATCHLIST_BUTTON_REMOVE = 5;

        watchlist:MakeText([[
You can add custom frames to "click" with your keybinds here.
Simply enter the name of the frame to handle, or hover over the frame and write "/dialogkey add" to add the frame under your mouse.

If you have trouble finding the name, try "/fstack", pressing ALT until the frame you want is highlighted. If there are random letters and numbers in the name (e.g. "GameMenuFrame.2722d8f518"), then the frame cannot be clicked by DialogKey.]]);
        watchlist:MakeSubmitInput("Add a Frame to watch", function(frameName) self:AddToWatchlist(frameName); end, "The name of the frame to click");
        watchlist:MakeHeader("Manage currently watched frames");
        watchlist:MakeText("If multiple frames are visible, the one highest on the list will be clicked.");
        local noFramesText = watchlist:MakeText(" * No frames are currently being watched * ");
        noFramesText:AddShownPredicate(function() return #self.orderedCustomFrames == 0; end);
        watchlist:MakeList(function() return self.orderedCustomFrames; end, function(getFrameName, index)
            Config:MakeMultiButton(
                function() return getFrameName() or ""; end,
                function(_, buttonIndex)
                    local frameName = getFrameName();
                    if not frameName then return; end

                    if buttonIndex == WATCHLIST_BUTTON_FIND then
                        local frame = ns.Core:GetFrameByName(frameName);
                        if frame then
                            ns.Core:Glow(frame, 0.25, true);
                        end
                    elseif buttonIndex == WATCHLIST_BUTTON_MOVE_UP then
                        self:SwapWatchlistFrames(index, index - 1);
                    elseif buttonIndex == WATCHLIST_BUTTON_MOVE_DOWN then
                        self:SwapWatchlistFrames(index, index + 1);
                    elseif buttonIndex == WATCHLIST_BUTTON_REMOVE then
                        self:RemoveFromWatchlist(frameName);
                    end
                end,
                nil,
                {
                    [WATCHLIST_BUTTON_KEYBINDS] = {
                        dropdown = self:MakeKeybindDropdown(
                            function()
                                local frameName = getFrameName();

                                return frameName and (db.customFrameKeybinds[frameName] or { all = true });
                            end,
                            function(selection)
                                local frameName = getFrameName();
                                if frameName then db.customFrameKeybinds[frameName] = selection; end
                            end
                        ),
                        tooltip = "Which keybinds can click this frame",
                    },
                    [WATCHLIST_BUTTON_FIND] = {
                        atlas = "common-search-magnifyingglass",
                        tooltip = "Find: show a short glow effect around the frame to make it easier to find",
                        isEnabled = function()
                            local frameName = getFrameName();

                            return frameName ~= nil and ns.Core:GetFrameByName(frameName) ~= nil;
                        end,
                    },
                    [WATCHLIST_BUTTON_MOVE_UP] = {
                        atlas = "ui-hud-actionbar-pageuparrow-up",
                        tooltip = "Move up: move the frame higher in the priority list",
                        isEnabled = function() return index > 1; end,
                    },
                    [WATCHLIST_BUTTON_MOVE_DOWN] = {
                        atlas = "ui-hud-actionbar-pagedownarrow-up",
                        tooltip = "Move down: move the frame lower in the priority list",
                        isEnabled = function() return index < #self.orderedCustomFrames; end,
                    },
                    [WATCHLIST_BUTTON_REMOVE] = {
                        atlas = CROSS_ATLAS,
                        tooltip = "Remove: remove the frame from the custom watchlist",
                    },
                }
            );
        end);
    end
end

--- Converts the options from before the keybind list. The old options themselves are kept, so older versions keep working
--- @param db table # the saved variables
function DialogKeyConfig:MigrateLegacyOptions(db)
    if db.keybinds or not db.keys then return; end

    --- @type DialogKeyKeybind[]
    local keybinds = {};
    for i = 1, 2 do
        local key = db.keys[i];
        if key and key ~= "" and not (keybinds[1] and keybinds[1].key == key) then
            table.insert(keybinds, { id = #keybinds + 1, key = key });
        end
    end
    db.keybinds = keybinds;
    db.nextKeybindID = #keybinds + 1;

    --- [old toggle] = { the action it controlled, the value that enabled the action }
    --- @type table<string, { [1]: DialogKeyKeybindAction, [2]: boolean }>
    local toggles = {
        handlePlayerChoice = { KeybindAction.PlayerChoice, true },
        dontAcceptInvite = { KeybindAction.AcceptInvite, false },
        dontAcceptInstanceLocks = { KeybindAction.AcceptInstanceLock, false },
        dontAcceptAbandonVote = { KeybindAction.AcceptAbandonVote, false },
        dontAcceptVoteKick = { KeybindAction.AcceptVoteKick, false },
        dontClickSummons = { KeybindAction.AcceptSummon, false },
        dontClickDuels = { KeybindAction.AcceptDuel, false },
        dontClickRevives = { KeybindAction.AcceptRevive, false },
        useSoulstoneRez = { KeybindAction.UseSoulstoneRez, true },
        dontClickReleases = { KeybindAction.ReleaseSpirit, false },
        postAuctions = { KeybindAction.PostAuctions, true },
        handleCraftingOrders = { KeybindAction.CraftingOrders, true },
    };
    db.keybindActions = CopyTable(self.defaultOptions.keybindActions);
    for toggle, info in pairs(toggles) do
        local action, enabledValue = info[1], info[2];
        if db[toggle] ~= nil then -- toggles newer than the saved variables keep the default
            db.keybindActions[action] = (db[toggle] == enabledValue) and { all = true } or {};
        end
    end

    db.customPopups = {};
    for text in pairs(db.dialogBlacklist or {}) do
        db.customPopups[text] = {};
    end

    local customFrames = db.customFrames or {};
    if select(2, next(customFrames)) == true then -- [frameName] = true, from before the list was ordered
        local i = 1;
        for frameName in pairs(customFrames) do
            customFrames[frameName] = i;
            i = i + 1;
        end
    end
end

function DialogKeyConfig:GuardAgainstGaps()
    local db = self.db;
    local count = 0;
    for _, _ in pairs(db.customFrames) do
        count = count + 1;
    end
    self.orderedCustomFrames = tInvert(db.customFrames);
    local orderedCount = 0;
    for _, _ in ipairs(self.orderedCustomFrames) do -- ipairs stops at the first gap
        orderedCount = orderedCount + 1;
    end
    if count ~= orderedCount then
        for i = 1, count do
            if self.orderedCustomFrames[i] == nil then
                local j = i + 1;
                while j < i+100 do -- exit after 100, to avoid infinite loops in case of issues
                    if self.orderedCustomFrames[j] then
                        self.orderedCustomFrames[i] = self.orderedCustomFrames[j];
                        self.orderedCustomFrames[j] = nil;
                        db.customFrames[self.orderedCustomFrames[i]] = i;
                        break;
                    end
                    j = j + 1;
                end
            end
        end
        self.orderedCustomFrames = tInvert(db.customFrames);
    end
end

function DialogKeyConfig:RemoveFromWatchlist(frameName)
    local db = self.db;
    local index = db.customFrames[frameName];
    if not index then return; end

    tremove(self.orderedCustomFrames, index);
    db.customFrames[frameName] = nil;
    db.customFrameKeybinds[frameName] = nil;

    for i = index, #self.orderedCustomFrames do
        db.customFrames[self.orderedCustomFrames[i]] = i;
    end
    self:Refresh();
end

function DialogKeyConfig:AddToWatchlist(frameName)
    local db = self.db;
    if db.customFrames[frameName] then return; end

    -- new frames go to the top, so they're clicked first and are in view right after adding them
    tinsert(self.orderedCustomFrames, 1, frameName);
    for i, name in ipairs(self.orderedCustomFrames) do
        db.customFrames[name] = i;
    end
    self:Refresh();
end

--- @param index1 number
--- @param index2 number
function DialogKeyConfig:SwapWatchlistFrames(index1, index2)
    local db = self.db;
    local frame1 = self.orderedCustomFrames[index1];
    local frame2 = self.orderedCustomFrames[index2];
    if not frame1 or not frame2 then return; end

    self.orderedCustomFrames[index1] = frame2;
    self.orderedCustomFrames[index2] = frame1;
    db.customFrames[frame1] = index2;
    db.customFrames[frame2] = index1;

    self:Refresh();
end

--- @param text string
function DialogKeyConfig:AddCustomPopup(text)
    local db = self.db;
    if text == "" or db.customPopups[text] then return; end

    db.customPopups[text] = {};
    self:Refresh();
end

--- @param text string
function DialogKeyConfig:RemoveCustomPopup(text)
    self.db.customPopups[text] = nil;
    self:Refresh();
end

--- @return string[]
function DialogKeyConfig:GetCustomPopupTexts()
    local texts = GetKeysArray(self.db.customPopups);
    table.sort(texts);

    return texts;
end

function DialogKeyConfig:AddKeybind()
    local db = self.db;
    table.insert(db.keybinds, { id = db.nextKeybindID });
    db.nextKeybindID = db.nextKeybindID + 1;
    self:Refresh();
end

--- @param keybindID number
function DialogKeyConfig:RemoveKeybind(keybindID)
    local db = self.db;
    for i, keybind in ipairs(db.keybinds) do
        if keybind.id == keybindID then
            table.remove(db.keybinds, i);
            break;
        end
    end
    for _, selections in ipairs({ db.keybindActions, db.customPopups, db.customFrameKeybinds }) do
        for _, selection in pairs(selections) do
            selection[keybindID] = nil;
        end
    end
    self:Refresh();
end

--- Updates the settings on screen after the keybinds or lists changed
function DialogKeyConfig:Refresh()
    Config:NotifyChange(true); -- the keybind dropdowns in every section show the keybinds' names
end

--- @param keybind DialogKeyKeybind
--- @param index number
--- @return string
function DialogKeyConfig:GetKeybindName(keybind, index)
    -- the raw key, as the keybind buttons show it; GetBindingText gives long or wrong names (e.g. "Left META" for `)
    if keybind.key and keybind.key ~= "" then return keybind.key; end

    return ("%s (%d)"):format(NOT_BOUND, index);
end

--- @param selection DialogKeyKeybindSelection
--- @param value number|string # a keybindID, KEYBIND_VALUE_ALL or KEYBIND_VALUE_NONE
--- @return boolean
function DialogKeyConfig:IsKeybindSelected(selection, value)
    if value == KEYBIND_VALUE_ALL then return selection.all or false; end
    if value == KEYBIND_VALUE_NONE then return next(selection) == nil; end

    return selection.all or selection[value] or false;
end

--- @param selection DialogKeyKeybindSelection
--- @param value number|string # a keybindID, KEYBIND_VALUE_ALL or KEYBIND_VALUE_NONE
--- @param selected boolean
--- @return DialogKeyKeybindSelection # a new selection
function DialogKeyConfig:GetChangedSelection(selection, value, selected)
    if value == KEYBIND_VALUE_ALL then return selected and { all = true } or {}; end

    --- @type DialogKeyKeybindSelection
    local newSelection = {};
    if value == KEYBIND_VALUE_NONE then return selected and newSelection or selection; end

    -- unticking one keybind while [All Keybinds] is ticked keeps the others
    for _, keybind in ipairs(self.db.keybinds) do
        if selection.all or selection[keybind.id] then newSelection[keybind.id] = true; end
    end
    newSelection[value] = selected or nil;

    return newSelection;
end

--- @param selection DialogKeyKeybindSelection
--- @return string
function DialogKeyConfig:GetSelectionSummary(selection)
    if selection.all then return "All keybinds"; end

    local names = {};
    for i, keybind in ipairs(self.db.keybinds) do
        if selection[keybind.id] then table.insert(names, self:GetKeybindName(keybind, i)); end
    end
    if not names[1] then return GRAY_FONT_COLOR:WrapTextInColorCode("None"); end

    return table.concat(names, LIST_DELIMITER);
end

--- A dropdown with checkboxes, to pick which keybinds may click something
--- @param getSelection fun(): DialogKeyKeybindSelection?
--- @param setSelection fun(selection: DialogKeyKeybindSelection)
--- @param onRemove fun()? # adds a [Remove] entry
--- @return NumyConfig_MultiSelectInfo
function DialogKeyConfig:MakeKeybindDropdown(getSelection, setSelection, onRemove)
    return {
        getOptions = function()
            --- @type NumyConfig_MultiSelectOption[]
            local options = { { text = "[All Keybinds]", value = KEYBIND_VALUE_ALL } };
            for i, keybind in ipairs(self.db.keybinds) do
                table.insert(options, { text = self:GetKeybindName(keybind, i), value = keybind.id });
            end
            table.insert(options, { text = "[None]", value = KEYBIND_VALUE_NONE });
            if onRemove then table.insert(options, { text = "[" .. REMOVE .. "]", onClick = onRemove }); end

            return options;
        end,
        isSelected = function(value) return self:IsKeybindSelected(getSelection() or {}, value); end,
        setSelected = function(value, selected) setSelection(self:GetChangedSelection(getSelection() or {}, value, selected)); end,
        getSummaryText = function() return self:GetSelectionSummary(getSelection() or {}); end,
    };
end

--- @param builder NumyConfigBuilder
--- @param label NumyConfig_DynamicString
--- @param tooltip string?
--- @param getSelection fun(): DialogKeyKeybindSelection?
--- @param setSelection fun(selection: DialogKeyKeybindSelection)
--- @param onRemove fun()? # adds a [Remove] entry
--- @param resetToDefault fun()? # called by the Defaults buttons
--- @return SettingsListElementInitializer
function DialogKeyConfig:MakeKeybindSelection(builder, label, tooltip, getSelection, setSelection, onRemove, resetToDefault)
    local dropdown = self:MakeKeybindDropdown(getSelection, setSelection, onRemove);

    return builder:MakeMultiSelectDropdown(label, tooltip, dropdown.getOptions, dropdown.isSelected, dropdown.setSelected, dropdown.getSummaryText, resetToDefault);
end

--- @param builder NumyConfigBuilder
--- @param action DialogKeyKeybindAction
--- @param label string
--- @param tooltip string
function DialogKeyConfig:MakeKeybindAction(builder, action, label, tooltip)
    local db = self.db;

    return self:MakeKeybindSelection(
        builder,
        label,
        tooltip,
        function() return db.keybindActions[action] or {}; end,
        function(selection) db.keybindActions[action] = selection; end,
        nil,
        function() db.keybindActions[action] = CopyTable(self.defaultOptions.keybindActions[action]); end
    );
end

--- A collapsible section; the controls made with the returned builder hide while it's collapsed
--- @param name string
--- @param tooltip string?
--- @return NumyConfigBuilder
function DialogKeyConfig:MakeSection(name, tooltip)
    local _, isExpanded = Config:MakeExpandableSection(name, tooltip);
    local builder = Config:MakeConfigBuilder(self.db, isExpanded);
    builder:SetDefaults(self.defaultOptions);

    return builder;
end
