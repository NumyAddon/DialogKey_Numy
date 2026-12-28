local name = ...;
--- @class DialogKeyNS
local ns = select(2, ...);

local GetFrameMetatable = _G.GetFrameMetatable or function() return getmetatable(CreateFrame('FRAME')); end;
local StripHyperlinks = C_StringUtil and C_StringUtil.StripHyperlinks or StripHyperlinks;

_G.DialogKeyNS = ns; -- expose ourselves to the world :)

--- @class DialogKey: AceAddon, NumyAceEvent-3.0, AceHook-3.0
local DialogKey = LibStub("AceAddon-3.0"):NewAddon(name, "NumyAceEvent-3.0", "AceHook-3.0");
ns.Core = DialogKey;

local defaultPopupBlacklist = { -- If a popup dialog contains one of these strings, don't click it
    AREA_SPIRIT_HEAL = true, -- Prevents cancelling the resurrection
    TOO_MANY_LUA_ERRORS = true,
    END_BOUND_TRADEABLE = true, EQUIP_BIND_TRADEABLE = true, -- Probably quite reasonable to make the user click on this one
    ADDON_ACTION_FORBIDDEN = true, -- Don't disable and reload UI on errors
    CONFIRM_LEAVE_RESTRICTED_CHALLENGE_MODE = true,
    WARN_LEAVE_RESTRICTED_CHALLENGE_MODE = true,
    SHARD_TRANSFER_IMMINENT_EVENT = true, SHARD_TRANSFER_IMMEDIATE = true, -- Forever's shard refresh popup
    VOTE_ABANDON_INSTANCE_WAIT = true, -- should wait until VOTE_ABANDON_INSTANCE_VOTE
};

local FrameType = ns.API.Enum.FrameType;
local KeybindAction = ns.KeybindAction;
local DialogKeyConfig = ns.DialogKeyConfig;

--- @type table<DialogKeyAPI.Enum.FrameType, DialogKeyKeybindAction>
local ACTION_BY_FRAME_TYPE = {
    [FrameType.Popup] = KeybindAction.OtherPopups,
    [FrameType.Quest] = KeybindAction.Quests,
    [FrameType.Gossip] = KeybindAction.Gossip,
    [FrameType.PlayerChoice] = KeybindAction.PlayerChoice,
    [FrameType.CraftingOrder] = KeybindAction.CraftingOrders,
    [FrameType.AuctionHouse] = KeybindAction.PostAuctions,
};

local function callFrameMethod(frame, method, ...)
    local functionRef = frame[method] or GetFrameMetatable().__index[method] or nop;
    local ok, result = pcall(functionRef, frame, ...);

    return ok and result or false;
end
--- @return string?
local function getFrameName(frame)
    return callFrameMethod(frame, 'GetDebugName') ---@diagnostic disable-line: return-type-mismatch
        or callFrameMethod(frame, 'GetName');
end
---@return Frame?
function DialogKey:GetFrameByName(frameName)
    local frameTable = _G;

    for keyName in string.gmatch(frameName, "([^.]+)") do
        if not frameTable[keyName] then return nil; end

        frameTable = frameTable[keyName];
    end

    return frameTable;
end

--- @type Button[]
DialogKey.playerChoiceButtons = {};
--- @type Button[]
DialogKey.specButtons = {};
DialogKey.activeOverrideBindings = {};
DialogKey.activeDeferClearBindings = {};
DialogKey.addonFrameRegistry = {};

DialogKey.dummyButton = CreateFrame("Button");

function DialogKey:OnInitialize()
    DialogKeyNumyDB = DialogKeyNumyDB or {};
    --- @type DialogKeyDB
    self.db = DialogKeyNumyDB;
    DialogKeyConfig:Init(self.db);

    self:InitGlowFrame();

    self:RegisterEvent("QUEST_GREETING");
    self:RegisterEvent("QUEST_LOG_UPDATE");
    self:RegisterEvent("QUEST_COMPLETE");
    self:RegisterEvent("PLAYER_REGEN_DISABLED");
    self:RegisterEvent("ADDON_LOADED");

    self:InitMainProxyFrame();

    self:SecureHook("QuestInfoItem_OnClick", "SelectItemReward");
    GossipFrame.GreetingPanel.ScrollBox:RegisterCallback("OnAcquiredFrame", self.OnGossipFrameAcquired, self);
    GossipFrame.GreetingPanel.ScrollBox:RegisterCallback("OnReleasedFrame", self.OnGossipFrameReleased, self);
    GossipFrame.GreetingPanel.ScrollBox:RegisterCallback(ScrollBoxListMixin.Event.OnDataProviderReassigned, self.OnGossipDataProviderChange, self);

    _G.SLASH_DIALOGKEY1 = '/dialogkey';
    _G.SLASH_DIALOGKEY2 = '/dkey';
    _G.SLASH_DIALOGKEY3 = '/dk';
    SlashCmdList['DIALOGKEY'] = function(msg)
        local func, args = strsplit(" ", msg, 2);
        if func == 'add' then
            self:AddFrame(args);
        elseif func == 'remove' then
            self:RemoveFrame(args);
        else
            ns.Config:OpenSettings();
        end
    end;
end

function DialogKey:ADDON_LOADED(_, addon)
    if addon == 'Blizzard_PlayerChoice' then
        self:SecureHook(PlayerChoiceFrame, "TryShow", "OnPlayerChoiceShow");
        self:SecureHookScript(PlayerChoiceFrame, "OnHide", "OnPlayerChoiceHide");
    elseif addon == 'Blizzard_PlayerSpells' then
        self:SecureHookScript(PlayerSpellsFrame.SpecFrame, "OnShow", "OnSpecFrameShow");
        self:SecureHookScript(PlayerSpellsFrame.SpecFrame, "OnHide", "OnSpecFrameHide");
    end
end

function DialogKey:QUEST_COMPLETE()
    self.itemChoice = (GetNumQuestChoices() > 1 and -1 or 1);
end

function DialogKey:QUEST_GREETING()
    RunNextFrame(function() self:EnumerateGossips(); end);
end

function DialogKey:QUEST_LOG_UPDATE()
    RunNextFrame(function() self:EnumerateGossips(); end);
end

function DialogKey:PLAYER_REGEN_DISABLED()
    -- Disable DialogKey fully upon entering combat
    self.frame:SetPropagateKeyboardInput(true);
    self:ClearOverrideBindings();
end

function DialogKey:InitGlowFrame()
    self.glowFrame = CreateFrame("Frame", nil, UIParent);
    self.glowFrame:SetPoint("CENTER", 0, 0);
    self.glowFrame:SetFrameStrata("TOOLTIP");
    self.glowFrame:SetSize(50, 50);
    self.glowFrame:SetScript("OnUpdate", function(...) self:GlowFrameUpdate(...); end);
    self.glowFrame:Hide();
    self.glowFrame.tex = self.glowFrame:CreateTexture();
    self.glowFrame.tex:SetAllPoints();
    self.glowFrame.tex:SetColorTexture(1, 1, 0, 0.5);
end

function DialogKey:InitMainProxyFrame()
    local frame = CreateFrame("Button", "DialogKey_Numy_MainClickProxyFrame", UIParent, "InsecureActionButtonTemplate");
    frame:RegisterForClicks("AnyUp", "AnyDown");
    frame:SetAttribute("type", "click");
    frame:SetAttribute("typerelease", "click");
    frame:SetScript("PreClick", function(_, _, down)
        if InCombatLockdown() then return; end

        local useOnDown = C_CVar.GetCVarBool("ActionButtonUseKeyDown");
        if down ~= useOnDown then return; end

        local clickButton = frame:GetAttribute("clickbutton"); --[[@as Button]]
        if not clickButton then return; end

        self:Glow(clickButton);
    end);
    frame:HookScript("OnClick", function(_, _, down)
        if InCombatLockdown() then return; end

        local useOnDown = C_CVar.GetCVarBool("ActionButtonUseKeyDown");
        if down ~= useOnDown then return; end

        self:ClearOverrideBindings(frame);
        frame:SetAttribute("clickbutton", nil);
        frame:SetPropagateKeyboardInput(true);
    end);
    frame:SetScript("OnKeyDown", function(_, ...) self:HandleKey(...); end);
    frame:SetFrameStrata("TOOLTIP"); -- Ensure we receive keyboard events first
    frame:EnableKeyboard(true);
    frame:SetPropagateKeyboardInput(true);

    self.frame = frame;
end

function DialogKey:OnPlayerChoiceShow()
    if not self:IsActionAllowed(KeybindAction.PlayerChoice) and not self.db.numKeysForPlayerChoice then return; end

    local frame = PlayerChoiceFrame;
    if not frame or not frame:IsVisible() then return; end

    local choiceInfo = C_PlayerChoice.GetCurrentPlayerChoiceInfo();
    if not choiceInfo then return; end

    local buttons = {};
    local i = 0;
    for _, option in ipairs(choiceInfo.options) do
        for _, button in ipairs(option.buttons) do
            if not button.hideButtonShowText or not button.text then
                i = i + 1;
                buttons[button.id] = i;
            end
        end
    end

    for option in frame.optionPools:EnumerateActive() do
        if option.buttons.buttonFramePool then
            for buttonFrame in option.buttons.buttonFramePool:EnumerateActive() do
                local button = buttonFrame.Button;
                local key = buttons[button.buttonID];
                if key and button and button.Text:GetText() then
                    if self.db.numKeysForPlayerChoice then
                        button.Text:SetText(key .. ' ' .. button.Text:GetText());
                    end
                    self.playerChoiceButtons[key] = button;
                end
            end
        end
    end
end

function DialogKey:OnPlayerChoiceHide()
    self.playerChoiceButtons = {};
end

function DialogKey:OnSpecFrameShow()
    --- @type FramePool<Frame, ClassSpecContentFrameTemplate>
    local framePool = PlayerSpellsFrame.SpecFrame.SpecContentFramePool;

    self.specButtons = {};
    for specContentFrame in framePool:EnumerateActive() do
        --- @type ClassSpecContentFrameTemplate
        local specContentFrame = specContentFrame;
        self.specButtons[specContentFrame.specIndex] = specContentFrame.ActivateButton;
        local text = self.db.handleSpecFrame and (specContentFrame.specIndex .. ' ' .. TALENT_SPEC_ACTIVATE) or TALENT_SPEC_ACTIVATE;
        specContentFrame.ActivateButton:SetText(text);
    end
end

function DialogKey:OnSpecFrameHide()
    self.specButtons = {};
end

function DialogKey:OnGossipDataProviderChange()
    self.frames = {};
    self.orderedGossipFrames = {};
    local scrollbox = GossipFrame.GreetingPanel.ScrollBox;
    local n = 1;
    for _, elementData in scrollbox:GetDataProvider():Enumerate() do
        local tag;
        if GOSSIP_BUTTON_TYPE_OPTION == elementData.buttonType then
            tag = "name";
        elseif GOSSIP_BUTTON_TYPE_AVAILABLE_QUEST == elementData.buttonType then
            tag = "title";
        elseif GOSSIP_BUTTON_TYPE_ACTIVE_QUEST == elementData.buttonType and (elementData.info.isComplete or not self.db.ignoreInProgressQuests) then
            tag = "title";
        end
        if tag then
            self.orderedGossipFrames[elementData] = n;
            if n <= 10 then
                local info = elementData.info;
                local oldText = info[tag];
                if info.flags and FlagsUtil.IsSet(info.flags, Enum.GossipOptionRecFlags.QuestLabelPrepend) then
                    oldText = GOSSIP_QUEST_OPTION_PREPEND:format(oldText);
                end
                if info.isIgnored then
                    oldText = IGNORED_QUEST_DISPLAY:format(oldText);
                elseif info.isTrivial then
                    oldText = TRIVIAL_QUEST_DISPLAY:format(oldText);
                end
                local newText = (n % 10) .. ". " .. (oldText:match("^%d. (.+)$") or oldText);

                elementData.info.DialogKeyNumy_Text = newText;
            end

            n = n + 1;
        end

        local calculatorFrame;
        if elementData.titleOptionButton then
            calculatorFrame = elementData.titleOptionButton;
        elseif elementData.availableQuestButton then
            calculatorFrame = elementData.availableQuestButton;
        elseif elementData.activeQuestButton then
            calculatorFrame = elementData.activeQuestButton;
        end
        if calculatorFrame and not calculatorFrame.DialogKeyNumy_Hooked then
            hooksecurefunc(calculatorFrame, 'Setup', function(_, info)
                if info.DialogKeyNumy_Text then
                    calculatorFrame:SetTextAndResize(info.DialogKeyNumy_Text);
                end
            end);
            calculatorFrame.DialogKeyNumy_Hooked = true;
        end
    end
end

--- @param frame GossipTitleButtonTemplate
--- @param elementData table
function DialogKey:OnGossipFrameAcquired(frame, elementData)
    if not self.db.numKeysForGossip then return; end

    local n = self.orderedGossipFrames[elementData];
    local newText = elementData.info and elementData.info.DialogKeyNumy_Text;

    if not n or n > 10 or not newText then return; end

    self.frames[n] = frame;
    frame:SetTextAndResize(newText);

    if not frame.DialogKeyNumy_Text then
        --- @param f GossipTitleButtonTemplate
        local function onSetText(f, text)
            local savedText = f.DialogKeyNumy_Text;
            if not savedText or savedText == "" or StripHyperlinks(savedText) == StripHyperlinks(text) then return; end

            f:SetTextAndResize(savedText);
        end
        hooksecurefunc(frame, 'SetText', onSetText);
        hooksecurefunc(frame, 'SetFormattedText', function(f, format, ...)
            local text = format:format(...);
            onSetText(f, text);
        end);
    end
    frame.DialogKeyNumy_Text = newText;
end

function DialogKey:OnGossipFrameReleased(frame)
    if frame.DialogKeyNumy_Text then
        frame.DialogKeyNumy_Text = "";
    end
end

--- @param keybindIDs DialogKeyKeybindIDs? # nil to accept popups that any keybind may click
--- @return Button|nil
function DialogKey:GetFirstValidPopupButton(keybindIDs)
    local popupFrames = {};
    if StaticPopup_ForEachShownDialog then
        StaticPopup_ForEachShownDialog(function(popup) if not popup.special then table.insert(popupFrames, popup); end end);
    else
        for i = 1, 4 do
            local popup = _G["StaticPopup" .. i];
            if popup and popup:IsVisible() then
                table.insert(popupFrames, popup);
            end
        end
    end
    table.sort(popupFrames, function(a, b) return a:GetTop() > b:GetTop(); end);
    for _, popupFrame in ipairs(popupFrames) do
        local button = self:GetPopupButton(popupFrame, keybindIDs);
        if button then
            return button;
        end
    end
end

--- @param popupFrame StaticPopupTemplate # One of the StaticPopup1-4 frames
--- @param keybindIDs DialogKeyKeybindIDs? # nil to accept popups that any keybind may click
--- @return Button|nil|false # The button to click, nil if no button should be clicked, false if the text is empty and should be checked again later
function DialogKey:GetPopupButton(popupFrame, keybindIDs)
    local fontString = popupFrame.GetTextFontString and popupFrame:GetTextFontString() or popupFrame.text; ---@diagnostic disable-line: undefined-field
    local text = fontString and fontString:GetText();
    local which = popupFrame.which; ---@diagnostic disable-line: undefined-field

    if defaultPopupBlacklist[which] then return; end

    local button1 = popupFrame.button1 or popupFrame:GetButton1(); ---@diagnostic disable-line: undefined-field
    local button2 = popupFrame.button2 or popupFrame:GetButton2(); ---@diagnostic disable-line: undefined-field

    -- Some popups have no text when they initially show, and instead get text applied OnUpdate (summons are an example)
    -- False is returned in that case, so we know to keep checking OnUpdate
    if not text or text == " " or text == "" then return false; end

    -- If resurrect dialog has three buttons, and the option is enabled, use the middle one instead of the first one (soulstone, etc.)
    -- Located before resurrect/release checks/returns so it happens even if you have releases/revives disabled
    -- Also, Check if Button2 is visible instead of Button3 since Recap is always 3; 2 is hidden if you can't soulstone rez

    -- the ordering here means that a revive will be taken before a battle rez before a release.
    -- if revives are disabled but soulstone battlerezzes *aren't*, nothing will happen if both are available!
    local canRelease = button1:GetText() == DEATH_RELEASE;
    if canRelease and button2:IsVisible() and self:IsActionAllowed(KeybindAction.UseSoulstoneRez, keybindIDs) then
        return button2;
    end

    -- The custom popup list overrides the popup types below; when several entries match, all of them must allow the keybind
    local lowerCaseText = text:lower();
    local matchesCustomPopup = false;
    for customText, selection in pairs(self.db.customPopups) do
        -- Prepend non-alphabetical characters with '%' to escape them
        local pattern = customText:gsub("%W", "%%%0"):gsub("%%%%s", ".+");
        if which == customText or lowerCaseText:find(pattern:lower()) then
            if not self:IsSelectionAllowed(selection, keybindIDs) then return; end

            matchesCustomPopup = true;
        end
    end

    if not matchesCustomPopup then
        local action = KeybindAction.OtherPopups;
        if canRelease then
            action = KeybindAction.ReleaseSpirit;
        elseif text == RECOVER_CORPSE or which == 'RESURRECT_NO_SICKNESS' or which == 'RESURRECT_NO_TIMER' then
            action = KeybindAction.AcceptRevive;
        elseif which == 'PARTY_INVITE' then
            action = KeybindAction.AcceptInvite;
        elseif which == 'CONFIRM_SUMMON' then
            action = KeybindAction.AcceptSummon;
        elseif which == 'DUEL_REQUESTED' then
            action = KeybindAction.AcceptDuel;
        elseif which == 'INSTANCE_LOCK' then
            action = KeybindAction.AcceptInstanceLock;
        elseif which == 'VOTE_ABANDON_INSTANCE_VOTE' then
            action = KeybindAction.AcceptAbandonVote;
        elseif which == 'VOTE_BOOT_PLAYER' then
            action = KeybindAction.AcceptVoteKick;
        end
        if not self:IsActionAllowed(action, keybindIDs) then return; end
    end

    return button1:IsVisible() and button1 or nil;
end

--- @param frame Button
function DialogKey:GuardDisabled(frame)
    if not self.db.ignoreDisabledButtons then return true; end

    return frame:IsEnabled() and frame:IsMouseClickEnabled();
end

--- @param keybindIDs DialogKeyKeybindIDs? # nil to accept frames that any keybind may click
--- @return Button|nil
function DialogKey:GetFirstVisibleCustomFrame(keybindIDs)
    for _, frameName in ipairs(DialogKeyConfig.orderedCustomFrames) do
        local frame = self:GetFrameByName(frameName);
        local selection = self.db.customFrameKeybinds[frameName];
        if
            frame and frame:IsVisible()
            and frame:IsObjectType('Button')
            and self:GuardDisabled(frame)
            and (not selection or self:IsSelectionAllowed(selection, keybindIDs)) -- frames without a selection use all keybinds
        then
            return frame;
        end
    end
end

--- @param keybindIDs DialogKeyKeybindIDs? # nil to accept frames that any keybind may click
--- @return Button|nil
function DialogKey:GetFirstVisibleCraftingOrderFrame(keybindIDs)
    if not self:IsActionAllowed(KeybindAction.CraftingOrders, keybindIDs) then return; end

    local frames = {
        "ProfessionsFrame.OrdersPage.OrderView.OrderInfo.StartOrderButton",
        "ProfessionsFrame.OrdersPage.OrderView.CreateButton",
        "ProfessionsFrame.OrdersPage.OrderView.CompleteOrderButton",
    };
    for _, frameName in ipairs(frames) do
        --- @type Button?
        local frame = self:GetFrameByName(frameName); ---@diagnostic disable-line: assign-type-mismatch
        if frame and frame:IsVisible() and self:GuardDisabled(frame) then
            return frame;
        end
    end
end

--- @param frameType DialogKeyAPI.Enum.FrameType
--- @param button Button|fun():Button|nil
function DialogKey:RegisterAddonFrame(frameType, button)
    self.addonFrameRegistry[frameType] = self.addonFrameRegistry[frameType] or {};
    self.addonFrameRegistry[frameType][button] = true;
end

--- @param frameType DialogKeyAPI.Enum.FrameType
--- @param button Button|fun():Button|nil
function DialogKey:UnregisterAddonFrame(frameType, button)
    self.addonFrameRegistry[frameType] = self.addonFrameRegistry[frameType] or {};
    self.addonFrameRegistry[frameType][button] = nil;
end

--- @param frameType DialogKeyAPI.Enum.FrameType
--- @return Button|nil
function DialogKey:GetFirstVisibleAddonFrame(frameType)
    local frames = self.addonFrameRegistry[frameType];
    if not frames then return nil; end

    for frame, _ in pairs(frames) do
        if type(frame) == "function" then
            frame = frame();
        end
        if frame and frame:IsVisible() and frame:IsObjectType('Button') and self:GuardDisabled(frame) then
            return frame;
        end
    end
end

--- @param frameType DialogKeyAPI.Enum.FrameType
--- @param keybindIDs DialogKeyKeybindIDs
function DialogKey:IsFrameTypeEnabled(frameType, keybindIDs)
    if frameType == FrameType.SpecFrame then return self.db.handleSpecFrame; end

    local action = ACTION_BY_FRAME_TYPE[frameType];

    return not action or self:IsActionAllowed(action, keybindIDs);
end

--- @param hasAddonFrame boolean
--- @param isModifiedKeybind boolean? # the key matched a keybind that includes the held modifiers
function DialogKey:ShouldIgnoreInput(hasAddonFrame, isModifiedKeybind)
    if InCombatLockdown() then return true; end

    if self.db.ignoreWithModifier and not isModifiedKeybind and (IsShiftKeyDown() or IsControlKeyDown() or IsAltKeyDown()) then return true; end

    -- Ignore input while typing, unless at the Send Mail confirmation while typing into it!
    local focus = GetCurrentKeyBoardFocus();
    if focus and not (self:GetFirstValidPopupButton() and (focus:GetName() == "SendMailNameEditBox" or focus:GetName() == "SendMailSubjectEditBox")) then return true; end

    -- Ignore input if there's nothing for DialogKey to click
    if
        not GossipFrame:IsVisible() and not QuestFrame:IsVisible() and not self:GetFirstValidPopupButton()
        and (not AuctionHouseFrame or not AuctionHouseFrame:IsVisible())
        and not self:GetFirstVisibleCraftingOrderFrame()
        and not self:GetFirstVisibleCustomFrame()
        and not next(self.playerChoiceButtons)
        and not next(self.specButtons)
        and not hasAddonFrame
    then
        return true;
    end

    return false;
end

--- subsequent calls will cancel any existing deferred call
--- @param owner Frame
--- @param delay number?
function DialogKey:DeferClearOverrideBindings(owner, delay)
    delay = delay or 0;
    if self.activeDeferClearBindings[owner] then
        self.activeDeferClearBindings[owner]:Cancel();
        self.activeDeferClearBindings[owner] = nil;
    end
    self.activeDeferClearBindings[owner] = C_Timer.NewTimer(delay, function()
        self:ClearOverrideBindings(owner);
        self.activeDeferClearBindings[owner] = nil;
    end);
end

-- Clears all override bindings associated with an owner, clears all override bindings if no owner is passed
--- @param owner Frame?
function DialogKey:ClearOverrideBindings(owner)
    if InCombatLockdown() then return; end

    if not owner then
        for owner, _ in pairs(self.activeOverrideBindings) do
            self:ClearOverrideBindings(owner);
        end

        return;
    end

    if self.activeDeferClearBindings[owner] then
        self.activeDeferClearBindings[owner]:Cancel();
        self.activeDeferClearBindings[owner] = nil;
    end
    if not self.activeOverrideBindings[owner] then return; end

    for key in pairs(self.activeOverrideBindings[owner]) do
        SetOverrideBinding(owner, true, key, nil); ---@diagnostic disable-line: param-type-mismatch
    end
    self.activeOverrideBindings[owner] = nil;
end

-- Set an override click binding, these bindings can safely perform secure actions
-- Override bindings, are temporary keybinds, which can only be modified out of combat; they are tied to an owner, and need to be cleared when the target is hidden
--- @param owner Frame
--- @param targetName string
--- @param keys string[]
function DialogKey:SetOverrideBindings(owner, targetName, keys)
    if InCombatLockdown() then return; end

    self:ClearOverrideBindings(owner);
    self.activeOverrideBindings[owner] = {};
    for _, key in pairs(keys) do
        self.activeOverrideBindings[owner][key] = owner;
        SetOverrideBindingClick(owner, true, key, targetName, 'LeftButton');
    end
end

--- @param frame Button
--- @param key string
function DialogKey:SetClickbuttonBinding(frame, key)
    if InCombatLockdown() then return; end

    self.frame:SetAttribute("clickbutton", frame);
    self:SetOverrideBindings(self.frame, self.frame:GetName(), { key });

    local useOnDown = C_CVar.GetCVarBool("ActionButtonUseKeyDown");
    -- just in case something goes horribly wrong, we do NOT want to get the user stuck in a situation where the keyboard stops working
    -- 5 seconds is a rather arbitrary amount of time to wait, but meh
    self:DeferClearOverrideBindings(self.frame, useOnDown and 0 or 5);
end

--- @param key string
--- @return DialogKeyKeybindIDs?
function DialogKey:GetKeybindIDs(key)
    local keybindIDs;
    for _, keybind in ipairs(self.db.keybinds) do
        if keybind.key == key then
            keybindIDs = keybindIDs or {};
            keybindIDs[keybind.id] = true;
        end
    end

    return keybindIDs;
end

--- @param selection DialogKeyKeybindSelection?
--- @param keybindIDs DialogKeyKeybindIDs? # nil checks whether any keybind is selected
function DialogKey:IsSelectionAllowed(selection, keybindIDs)
    if not selection then return false; end
    if selection.all then return true; end
    if not keybindIDs then return next(selection) ~= nil; end

    for keybindID in pairs(keybindIDs) do
        if selection[keybindID] then return true; end
    end

    return false;
end

--- @param action DialogKeyKeybindAction
--- @param keybindIDs DialogKeyKeybindIDs? # nil checks whether any keybind is selected
function DialogKey:IsActionAllowed(action, keybindIDs)
    return self:IsSelectionAllowed(self.db.keybindActions[action], keybindIDs);
end

--- @param key string
function DialogKey:HandleKey(key)
    if not InCombatLockdown() then self.frame:SetPropagateKeyboardInput(true); end
    local keyChord = CreateKeyChordStringUsingMetaKeyState(key);
    -- a keybind with exactly the held modifiers wins; otherwise a keybind without modifiers also works while modifiers are held
    local keybindIDs = keyChord ~= key and self:GetKeybindIDs(keyChord) or nil;
    local isModifiedKeybind = keybindIDs ~= nil;
    keybindIDs = keybindIDs or self:GetKeybindIDs(key);
    local numberKey = tonumber(key);
    if key == "0" or (key == "NUMPAD0" and self.db.treatNumpadAsNumbers) then
        numberKey = 10;
    elseif key:match("^NUMPAD") and self.db.treatNumpadAsNumbers then
        numberKey = tonumber((key:gsub("NUMPAD", "")));
    end
    if not keybindIDs and not numberKey then return; end
    -- ensure modified keys are ignored if there's already an explicit (non-DK) binding for them
    if keyChord ~= key and not isModifiedKeybind and GetBindingAction(keyChord, true) ~= "" then return; end

    --- @param action DialogKeyKeybindAction
    local function allows(action)
        return keybindIDs and self:IsActionAllowed(action, keybindIDs) or false;
    end

    --- @type table<DialogKeyAPI.Enum.FrameType, Button>
    local addonFrames = {};
    local hasAddonFrame = false;
    if keybindIDs then
        for frameType, _ in pairs(self.addonFrameRegistry) do
            if self:IsFrameTypeEnabled(frameType, keybindIDs) then
                hasAddonFrame = true;
                addonFrames[frameType] = self:GetFirstVisibleAddonFrame(frameType);
            end
        end
    end

    if self:ShouldIgnoreInput(hasAddonFrame, isModifiedKeybind) then return; end

    if keybindIDs then
        -- Popups
        local popupButton = addonFrames[FrameType.Popup] or self:GetFirstValidPopupButton(keybindIDs);
        if popupButton then
            self:SetClickbuttonBinding(popupButton, keyChord);

            return;
        end

        -- Crafting Orders
        local craftingOrderFrame = addonFrames[FrameType.CraftingOrder] or self:GetFirstVisibleCraftingOrderFrame(keybindIDs);
        if craftingOrderFrame then
            self:SetClickbuttonBinding(craftingOrderFrame, keyChord);

            return;
        end

        -- Custom Frames
        local customFrame = addonFrames[FrameType.CustomFrame] or self:GetFirstVisibleCustomFrame(keybindIDs);
        if customFrame then
            self:SetClickbuttonBinding(customFrame, keyChord);

            return;
        end

        -- Auction House
        if addonFrames[FrameType.AuctionHouse] or (allows(KeybindAction.PostAuctions) and AuctionHouseFrame and AuctionHouseFrame:IsVisible()) then
            local button = addonFrames[FrameType.AuctionHouse]
                or (AuctionHouseFrame.displayMode == AuctionHouseFrameDisplayMode.CommoditiesSell and AuctionHouseFrame.CommoditiesSellFrame.PostButton)
                or (AuctionHouseFrame.displayMode == AuctionHouseFrameDisplayMode.ItemSell and AuctionHouseFrame.ItemSellFrame.PostButton);
            if button then
                self:SetClickbuttonBinding(button, keyChord);

                return;
            end
        end

        -- Quest progress/completion
        if allows(KeybindAction.Quests) then
            local questButton;
            if addonFrames[FrameType.Quest] then
                questButton = addonFrames[FrameType.Quest];
            elseif QuestFrameProgressPanel:IsVisible() then -- Complete Quest
                if not QuestFrameCompleteButton:IsEnabled() and self.db.ignoreDisabledButtons then
                    -- click "Cencel" button when "Complete" is disabled on progress panel
                    questButton = QuestFrameGoodbyeButton;
                else
                    questButton = QuestFrameCompleteButton;
                end
            elseif QuestFrameDetailPanel:IsVisible() then -- Accept Quest
                questButton = QuestFrameAcceptButton;
            end
            if questButton then
                self:SetClickbuttonBinding(questButton, keyChord);

                return;
            elseif QuestFrameRewardPanel:IsVisible() then -- Take Quest Reward - using manual API
                self.frame:SetPropagateKeyboardInput(false);
                if self.itemChoice == -1 and GetNumQuestChoices() > 1 then
                    QuestChooseRewardError();
                else
                    self:Glow(QuestFrameCompleteQuestButton);
                    GetQuestReward(self.itemChoice);
                end

                return;
            end
        end
    end

    -- Player Choice
    local doPlayerChoice = allows(KeybindAction.PlayerChoice);
    if
        addonFrames[FrameType.PlayerChoice] or
        ((doPlayerChoice or (self.db.numKeysForPlayerChoice and numberKey)) and next(self.playerChoiceButtons))
    then
        local button = addonFrames[FrameType.PlayerChoice] or self.playerChoiceButtons[doPlayerChoice and 1 or numberKey];
        if button and (not self.db.ignoreDisabledButtons or button:IsEnabled()) then
            self:SetClickbuttonBinding(button, keyChord);

            return;
        end
    end

    -- Spec Frame
    if addonFrames[FrameType.SpecFrame] or (self.db.handleSpecFrame and numberKey and next(self.specButtons)) then
        local button = addonFrames[FrameType.SpecFrame] or self.specButtons[numberKey];
        if button then
            -- blocks keybind for currently selected spec index
            if not button:IsVisible() then button = self.dummyButton; end
            self:SetClickbuttonBinding(button, keyChord);

            return;
        end
    end

    -- a keybind acts as "1" on the gossip options
    local doGossip = allows(KeybindAction.Gossip);
    local impliedNumberKey = doGossip and 1 or numberKey;

    -- GossipFrame
    if addonFrames[FrameType.Gossip] or ((doGossip or self.db.numKeysForGossip) and GossipFrame.GreetingPanel:IsVisible()) then
        if addonFrames[FrameType.Gossip] then
            self:SetClickbuttonBinding(addonFrames[FrameType.Gossip], keyChord);

            return;
        end

        while impliedNumberKey and impliedNumberKey > 0 and impliedNumberKey <= #self.frames do
            local choice = self.frames[impliedNumberKey] and self.frames[impliedNumberKey].GetElementData and self.frames[impliedNumberKey].GetElementData();
            -- Skip grey quest (active but not completed) when pressing DialogKey
            if doGossip and choice and choice.info and choice.info.questID and choice.activeQuestButton and not choice.info.isComplete and self.db.ignoreDisabledButtons then
                impliedNumberKey = impliedNumberKey + 1;
            else
                self:SetClickbuttonBinding(self.frames[impliedNumberKey], keyChord);

                return;
            end
        end
    end

    -- QuestFrame
    if (doGossip or self.db.numKeysForGossip) and QuestFrameGreetingPanel:IsVisible() and self.frame then
        while impliedNumberKey and impliedNumberKey > 0 and impliedNumberKey <= #self.frames do
            local _, is_complete = GetActiveTitle(impliedNumberKey);
            if doGossip and not is_complete and self.frames[impliedNumberKey].isActive == 1 and self.db.ignoreDisabledButtons then
                impliedNumberKey = impliedNumberKey + 1;
                if impliedNumberKey > #self.frames then
                    doGossip = false;
                    impliedNumberKey = 1;
                end
            else
                self:SetClickbuttonBinding(self.frames[impliedNumberKey], keyChord);

                return;
            end
        end
    end

    -- QuestReward Frame (select item)
    if self.db.numKeysForQuestRewards and numberKey and numberKey <= GetNumQuestChoices() and QuestFrameRewardPanel:IsVisible() then
        local itemFrame = GetClickFrame("QuestInfoRewardsFrameQuestInfoItem" .. numberKey);
        if itemFrame then
            self.itemChoice = numberKey;
            self:SetClickbuttonBinding(itemFrame, keyChord);

            return;
        end
    end
end

-- QuestInfoItem_OnClick secure handler
-- allows DialogKey to update the selected quest reward when clicked as opposed to using a keybind.
function DialogKey:SelectItemReward()
    for i = 1, GetNumQuestChoices() do
        if GetClickFrame("QuestInfoRewardsFrameQuestInfoItem" .. i):IsMouseOver() then
            self.itemChoice = i;
            break;
        end
    end
end

-- Prefix list of QuestGreetingFrame options with 1., 2., 3. etc.
-- Also builds DialogKey.frames, used to click said options
function DialogKey:EnumerateGossips()
    if not QuestFrameGreetingPanel:IsVisible() then return; end

    local checkQuestsToHandle = false;
    local questsToHandle = {};

    if self.db.ignoreInProgressQuests then
        checkQuestsToHandle = true;
        local numActiveQuests = GetNumActiveQuests();
        local numAvailableQuests = GetNumAvailableQuests();
        for i = 1, numActiveQuests do
            local _, isComplete = GetActiveTitle(i);
            questsToHandle[i] = isComplete;
        end
        for i = (numActiveQuests + 1), (numActiveQuests + numAvailableQuests) do
            questsToHandle[i] = true;
        end
    end

    local frames = {};
    self.frames = {};
    if QuestFrameGreetingPanel and QuestFrameGreetingPanel.titleButtonPool then ---@diagnostic disable-line: undefined-field
        --- @type FramePool<Button, QuestTitleButtonTemplate>
        local pool = QuestFrameGreetingPanel.titleButtonPool; ---@diagnostic disable-line: undefined-field
        for tab in (pool:EnumerateActive()) do
            if tab:GetObjectType() == "Button" then
                table.insert(frames, tab);
            end
        end
    elseif QuestFrameGreetingPanel and not QuestFrameGreetingPanel.titleButtonPool then ---@diagnostic disable-line: undefined-field
        --- @type ScriptRegion[]
        local children = { QuestGreetingScrollChildFrame:GetChildren() };
        for _, child in ipairs(children) do
            if child:GetObjectType() == "Button" and child:IsVisible() then
                table.insert(frames, child);
            end
        end
    else
        return;
    end

    table.sort(frames, function(a, b)
        if a.GetOrderIndex then
            return a:GetOrderIndex() < b:GetOrderIndex();
        else
            return a:GetTop() > b:GetTop();
        end
    end);

    if self.db.numKeysForGossip then
        local n = 1;
        for i, frame in ipairs(frames) do
            if not checkQuestsToHandle or questsToHandle[i] then
                if n > 10 then break; end

                local oldText = frame:GetText();
                local newText = (n % 10) .. ". " .. (oldText:match("^%d. (.+)$") or oldText);
                frame:SetText(newText);

                -- Make the button taller if the text inside is wrapped to multiple lines
                frame:SetHeight(frame:GetFontString():GetHeight() + 2);
                n = n + 1;
            end
        end
    end
    for i, frame in ipairs(frames) do
        if not checkQuestsToHandle or questsToHandle[i] then
            table.insert(self.frames, frame);
        end
    end
end

-- Glow Functions --
--- @param frame Frame
--- @param speedModifier number? # increasing this number will speed up the fade out of the glow
--- @param forceShow boolean? # if true, the glow will be shown regardless of the showGlow setting
function DialogKey:Glow(frame, speedModifier, forceShow)
    if self.db.showGlow or forceShow then
        self.glowFrame:SetAllPoints(frame);
        self.glowFrame.tex:SetColorTexture(1, 1, 0, 0.5);
        self.glowFrame:Show();
        self.glowFrame:SetAlpha(1);
        self.glowFrame.speedModifier = speedModifier or 1;
    end
end

-- Fades out the glow frame
function DialogKey:GlowFrameUpdate(frame, delta)
    local alpha = frame:GetAlpha() - (delta * 3 * frame.speedModifier);
    if alpha < 0 then
        alpha = 0;
    end
    frame:SetAlpha(alpha);
    if frame:GetAlpha() <= 0 then frame:Hide(); end
end

function DialogKey:print(...)
    print("|cffd2b48c[DialogKey]|r ", ...);
end

function DialogKey:AddFrame(frameName)
    local frame;
    if not frameName then
        frame, frameName = self:GetFrameUnderCursor();
    else
        frame = self:GetFrameByName(frameName);
    end

    if not frame then
        self:print("No clickable frame found under your mouse. Try /fstack and find the name of the frame, and add it manually with /dialogkey add <frameName>");

        return;
    end

    if self.db.customFrames[frameName] then
        self:print("Frame is already on the watchlist:", frameName);
        self:Glow(frame, 0.25, true);

        return;
    end

    DialogKeyConfig:AddToWatchlist(frameName);
    self:Glow(frame, 0.25, true);
    self:print("Added frame:", frameName, ". Remove it again with /dialogkey remove; or in the options UI.");
end

function DialogKey:RemoveFrame(frameName)
    local frame;
    if not frameName then
        frame, frameName = self:GetFrameUnderCursor();
    else
        frame = self:GetFrameByName(frameName);
    end

    if not frame then
        self:print("No clickable frame found under your mouse. Try /fstack and find the name of the frame, and remove it manually with /dialogkey remove <frameName>");

        return;
    end

    local index = self.db.customFrames[frameName];
    if not index then
        self:print("The clickable frame under your mouse isn't on the custom watchlist:", frameName);
        self:Glow(frame, 0.25, true);

        return;
    end

    DialogKeyConfig:RemoveFromWatchlist(frameName);
    self:Glow(frame, 0.25, true);
    self:print("Removed frame:", frameName);
end

--- Returns the first clickable frame that has mouse focus
--- @return Frame?, string? # The frame under the cursor, and its name; or nil
function DialogKey:GetFrameUnderCursor()
    for _, frame in ipairs(GetMouseFoci()) do
        if
            frame ~= WorldFrame
            and frame ~= UIParent
            and not callFrameMethod(frame, 'IsForbidden')
            and callFrameMethod(frame, 'HasScript', 'OnClick')
            and getFrameName(frame)
            and self:GetFrameByName(getFrameName(frame))
        then
            return frame, getFrameName(frame); ---@diagnostic disable-line: return-type-mismatch
        end
    end
end
