local panel = CreateFrame("Frame", "BuffMeOptionsPanel")
panel.name = "Buff Me"

-- InterfaceOptions_AddCategory is replaced on this client by the Settings API
-- (Settings.RegisterCanvasLayoutCategory / RegisterCanvasLayoutSubcategory +
-- RegisterAddOnCategory), introduced with the 10.0 options-panel rebuild. Falls back to
-- the legacy global if Settings isn't present. `panel.parent` (a name string, matching the
-- old InterfaceOptions convention used elsewhere in this file) is resolved to the actual
-- parent category object registered earlier in this file's load order — every sub-panel
-- here sets `.parent = "Buff Me"`, and the main panel is always registered first.
local categoryByName = {}
local function BuffMe_AddOptionsCategory(optionsPanel)
    if Settings and Settings.RegisterCanvasLayoutCategory then
        local category
        if optionsPanel.parent and categoryByName[optionsPanel.parent] and Settings.RegisterCanvasLayoutSubcategory then
            category = Settings.RegisterCanvasLayoutSubcategory(categoryByName[optionsPanel.parent], optionsPanel, optionsPanel.name)
        else
            category = Settings.RegisterCanvasLayoutCategory(optionsPanel, optionsPanel.name)
        end
        if category then
            Settings.RegisterAddOnCategory(category)
            categoryByName[optionsPanel.name] = category
        end
    elseif InterfaceOptions_AddCategory then
        InterfaceOptions_AddCategory(optionsPanel)
    end
end

-- ── Scrollable content area ───────────────────────────────────────────────────
-- The InterfaceOptions panel is ~546px tall; our content exceeds that, so we
-- wrap everything in a scroll frame.

local optScroll = CreateFrame("ScrollFrame", "BuffMeOptionsScroll", panel, "UIPanelScrollFrameTemplate")
optScroll:SetPoint("TOPLEFT",     panel, "TOPLEFT",     10,  -6)
optScroll:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", -28,  8)

local optContent = CreateFrame("Frame", "BuffMeOptionsContent", optScroll)
optContent:SetWidth(380)
optContent:SetHeight(420)
optScroll:SetScrollChild(optContent)

-- ── Helpers ───────────────────────────────────────────────────────────────────

-- Invisible 1px frame used as a top-of-content anchor for the first SectionHeader.
local _contentTop = CreateFrame("Frame", nil, optContent)
_contentTop:SetPoint("TOPLEFT", optContent, "TOPLEFT", 0, 0)
_contentTop:SetSize(1, 1)

local function SectionHeader(anchorTo, label, desc)
    local hdr = optContent:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    hdr:SetPoint("TOPLEFT", anchorTo, "BOTTOMLEFT", 0, -20)
    hdr:SetTextColor(1, 0.82, 0)
    hdr:SetText(label)

    if not desc then return hdr end

    local descFS = optContent:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    descFS:SetPoint("TOPLEFT", hdr, "BOTTOMLEFT", 0, -4)
    descFS:SetWidth(360)
    descFS:SetJustifyH("LEFT")
    descFS:SetText(desc)
    return descFS
end

local function Checkbox(name, anchorTo, yOffset, labelText, tipText, parent)
    local cb = CreateFrame("CheckButton", name, parent or optContent, "UICheckButtonTemplate")
    cb:SetSize(24, 24)
    cb:SetPoint("TOPLEFT", anchorTo, "BOTTOMLEFT", 0, yOffset)

    local label = cb:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    label:SetPoint("LEFT", cb, "RIGHT", 4, 0)
    label:SetText(labelText)

    if tipText then
        cb:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:SetText(tipText, nil, nil, nil, nil, true)
            GameTooltip:Show()
        end)
        cb:SetScript("OnLeave", function() GameTooltip:Hide() end)
    end

    return cb
end

local function ButtonTip(btn, text)
    btn:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText(text, nil, nil, nil, nil, true)
        GameTooltip:Show()
    end)
    btn:SetScript("OnLeave", function() GameTooltip:Hide() end)
end

-- ── PAGE TITLE ────────────────────────────────────────────────────────────────

local pageTitle = optContent:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
pageTitle:SetPoint("TOPLEFT", _contentTop, "BOTTOMLEFT", 0, -16)
pageTitle:SetTextColor(1, 0.82, 0)
pageTitle:SetText("General")

local pageTitleDesc = optContent:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
pageTitleDesc:SetPoint("TOPLEFT", pageTitle, "BOTTOMLEFT", 0, -6)
pageTitleDesc:SetWidth(360)
pageTitleDesc:SetJustifyH("LEFT")
pageTitleDesc:SetText("Configure the Buff Me! button, icons, and appearance. Spell learning and diagnostics are managed per character.")

-- ── ICONS ─────────────────────────────────────────────────────────────────────

local genLine = SectionHeader(pageTitleDesc, "Icons",
    "Choose which icons appear alongside the button to preview the next action.")

local showTargetCB = Checkbox("BuffMeShowTargetCB", genLine, -14, "Show Target Icon",
    "Display a portrait of the party member about to receive the next buff.\nMouse over the icon to see the unit tooltip.")

local showSpellCB = Checkbox("BuffMeShowSpellCB", showTargetCB, -14, "Show Spell Icon",
    "Display the icon for the spell about to be cast.\nMouse over the icon to see the spell tooltip.\nRight-click the icon to ignore that spell.")

-- ── BUTTON ────────────────────────────────────────────────────────────────────

local btnLine = SectionHeader(showSpellCB, "Button",
    "Controls the button's position, scale, tooltip, and idle behaviour.")

-- Anchor controls
local anchorBtn = CreateFrame("Button", "BuffMeAnchorToggleButton", optContent, "UIPanelButtonTemplate")
anchorBtn:SetSize(140, 24)
anchorBtn:SetPoint("TOPLEFT", btnLine, "BOTTOMLEFT", 0, 0)
ButtonTip(anchorBtn, "Lock the button in place to prevent accidental dragging.\nWhen unlocked, hover the button and drag the title bar.")

local resetBtn = CreateFrame("Button", "BuffMeResetPositionButton", optContent, "UIPanelButtonTemplate")
resetBtn:SetSize(140, 24)
resetBtn:SetPoint("LEFT", anchorBtn, "RIGHT", 8, 0)
resetBtn:SetText("Reset Position")
resetBtn:SetScript("OnClick", function()
    if BuffMe_ResetPosition then BuffMe_ResetPosition() end
end)
ButtonTip(resetBtn, "Return the button to its default position on screen.")

-- FIXED 2026-12-05 (two iterations): an earlier attempt tried to make the macro match
-- the button's "useOnKeyDown" edge, even passing an explicit "down" word to /click --
-- that didn't work either, because /click (and the underlying :Click() method) can
-- ONLY ever synthesize an UP-edge click, confirmed via BuffMeCharDB.castButtonDiagnostics
-- (down=false logged no matter what argument was passed). The real fix was in ui.lua:
-- the button's protected dispatch is now permanently forced to the UP edge
-- ("useOnKeyDown" = false, not CVar-matched), which both a real click (every click
-- releases too) and a plain "/click" can reliably trigger. No edge-matching needed here
-- anymore -- kept as a named function only because two call sites below share it.
local function BuildClickMacro(buttonName)
    return "/click " .. buttonName .. " LeftButton"
end

local function CreateOrUpdateMacro(macroName, isCharacterSpecific, macroBody, numSlotsGetter, slotLabel)
    local MACRO_ICON = 1  -- numeric icon index required by this client build
    local idx = GetMacroIndexByName(macroName)
    if idx and idx > 0 then
        EditMacro(idx, macroName, MACRO_ICON, macroBody, nil)
        DEFAULT_CHAT_FRAME:AddMessage("|cff00ccff[Buff Me]|r Macro updated.")
    else
        local numExisting = numSlotsGetter()
        if numExisting >= 18 then
            DEFAULT_CHAT_FRAME:AddMessage(
                "|cffff4444[Buff Me]|r Cannot create macro: " .. slotLabel .. " macro slots are full (18/18).")
            return
        end
        CreateMacro(macroName, MACRO_ICON, macroBody, isCharacterSpecific)
        DEFAULT_CHAT_FRAME:AddMessage(
            "|cff00ccff[Buff Me]|r Macro created! Open your macro book (Shift-click a bag slot or type /macro) " ..
            "and drag \"" .. macroName .. "\" to your action bar.")
    end
end

local createMacroBtn = CreateFrame("Button", "BuffMeCreateMacroButton", optContent, "UIPanelButtonTemplate")
createMacroBtn:SetSize(140, 24)
createMacroBtn:SetPoint("TOPLEFT", anchorBtn, "BOTTOMLEFT", 0, -8)
createMacroBtn:SetText("Create General Macro")
ButtonTip(createMacroBtn,
    "Create a general (account-wide) macro called \"Buff Me\" in your macro book.\n" ..
    "Drag it to your action bar to cast buffs from there.\n" ..
    "Clicking it is identical to clicking the Buff Me! button.")
createMacroBtn:SetScript("OnClick", function()
    CreateOrUpdateMacro("Buff Me", nil, BuildClickMacro("BuffMeButton"),
        function() return (GetNumMacros()) end, "general")
end)

-- Create Macro (character-specific -- a separate macro-book tab/namespace from the general
-- one above, so it needs its own name ("Buff Me (Char)") to avoid GetMacroIndexByName
-- matching the general macro instead of creating/editing a distinct character one.
local createCharMacroBtn = CreateFrame("Button", "BuffMeCreateCharMacroButton", optContent, "UIPanelButtonTemplate")
createCharMacroBtn:SetSize(140, 24)
createCharMacroBtn:SetPoint("TOPLEFT", createMacroBtn, "BOTTOMLEFT", 0, -8)
createCharMacroBtn:SetText("Create Character Macro")
ButtonTip(createCharMacroBtn,
    "Create a character-specific macro called \"Buff Me (Char)\" in your macro book.\n" ..
    "Only this character can see/use it -- handy if different characters\n" ..
    "want different action bar layouts for the same Buff Me button.")
createCharMacroBtn:SetScript("OnClick", function()
    CreateOrUpdateMacro("Buff Me (Char)", 1, BuildClickMacro("BuffMeButton"),
        function() return (select(2, GetNumMacros())) end, "character")
end)

-- Register with Clique (side-by-side with Create Macro)
local cliqueBtn = CreateFrame("Button", "BuffMeCliqueRegisterButton", optContent, "UIPanelButtonTemplate")
cliqueBtn:SetSize(140, 24)
cliqueBtn:SetPoint("LEFT", createMacroBtn, "RIGHT", 8, 0)
cliqueBtn:SetText("Register w/ Clique")
ButtonTip(cliqueBtn,
    "Add a Clique binding: Alt+click any unit frame to cast the best\n" ..
    "available buff on that unit.\n" ..
    "Requires the Clique addon to be loaded. You can change or\n" ..
    "remove the binding in Clique's settings (/clique).")
cliqueBtn:SetScript("OnClick", function()
    if not Clique then
        DEFAULT_CHAT_FRAME:AddMessage(
            "|cffff4444[Buff Me]|r Clique is not loaded. Install and enable the Clique addon first.")
        return
    end
    -- Check for an existing BuffMeHoverButton binding to avoid duplicates
    if Clique.bindings then
        for _, binding in ipairs(Clique.bindings) do
            if binding.type == "macro" and binding.macrotext
               and binding.macrotext:find("BuffMeHoverButton", 1, true) then
                DEFAULT_CHAT_FRAME:AddMessage(
                    "|cff00ccff[Buff Me]|r Clique binding already registered.\n" ..
                    "Edit or remove it in Clique's settings (/clique).")
                return
            end
        end
    end
    local ok = Clique:AddBinding({
        key       = "ALT-BUTTON1",
        type      = "macro",
        -- Same click-edge fix as BuildClickMacro above -- BuffMeHoverButton is wired
        -- the exact same way (ui.lua, RegisterForClicks("AnyDown", "AnyUp") +
        -- useOnKeyDown), so a plain "/click BuffMeHoverButton" (default edge: up) would
        -- have the same silent-no-op risk whenever ActionButtonUseKeyDown is enabled.
        macrotext = BuildClickMacro("BuffMeHoverButton"),
        sets      = { default = true },
    })
    if ok then
        DEFAULT_CHAT_FRAME:AddMessage(
            "|cff00ccff[Buff Me]|r Clique binding registered!\n" ..
            "Alt+click any unit frame to cast the best available buff on that unit.\n" ..
            "Change the key in Clique settings (/clique).")
    else
        DEFAULT_CHAT_FRAME:AddMessage(
            "|cffff4444[Buff Me]|r Could not register Clique binding. " ..
            "Try again out of combat.")
    end
end)

-- Scale
local scaleLabel = optContent:CreateFontString(nil, "ARTWORK", "GameFontNormal")
scaleLabel:SetPoint("TOPLEFT", createCharMacroBtn, "BOTTOMLEFT", 0, -14)
scaleLabel:SetText("Button Scale")

local scaleSlider = CreateFrame("Slider", "BuffMeScaleSlider", optContent, "OptionsSliderTemplate")
scaleSlider:SetWidth(200)
scaleSlider:SetMinMaxValues(50, 200)
scaleSlider:SetValueStep(5)
scaleSlider:SetPoint("TOPLEFT", scaleLabel, "BOTTOMLEFT", 8, -8)
_G["BuffMeScaleSliderLow"]:SetText("50%")
_G["BuffMeScaleSliderHigh"]:SetText("200%")
_G["BuffMeScaleSliderText"]:SetText("")

local scaleValueText = optContent:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
scaleValueText:SetPoint("LEFT", scaleSlider, "RIGHT", 10, 0)

scaleSlider:SetScript("OnValueChanged", function(self, value)
    value = math.floor(value / 5 + 0.5) * 5
    scaleValueText:SetText(value .. "%")
    if BuffMeDB then
        BuffMeDB.uiScale = value / 100
        if BuffMe_ApplyScale then BuffMe_ApplyScale(BuffMeDB.uiScale) end
    end
end)

-- Show Tooltip
local showTooltipCB = Checkbox("BuffMeShowTooltipCB", scaleSlider, -12,
    "Show button tooltip",
    "Show a tooltip when hovering the button with the next spell, target, and queue count.")

showTooltipCB:SetScript("OnClick", function(self)
    if not BuffMeDB then return end
    BuffMeDB.showTooltip = self:GetChecked() and true or false
end)

-- Grey when idle
local greyWhenIdleCB = Checkbox("BuffMeGreyWhenIdleCB", showTooltipCB, -6,
    "Grey out when nothing to do",
    "Disable and grey out the button when all party members are fully buffed.\nIn combat the button is always greyed out regardless of this setting.")

greyWhenIdleCB:SetScript("OnClick", function(self)
    if not BuffMeDB then return end
    BuffMeDB.greyWhenIdle = self:GetChecked() and true or false
    if BuffMe_ApplyIdleState then BuffMe_ApplyIdleState() end
end)

-- Idle Opacity
local opacityLabel = optContent:CreateFontString(nil, "ARTWORK", "GameFontNormal")
opacityLabel:SetPoint("TOPLEFT", greyWhenIdleCB, "BOTTOMLEFT", 0, -16)
opacityLabel:SetText("Idle Opacity")

local opacitySlider = CreateFrame("Slider", "BuffMeOpacitySlider", optContent, "OptionsSliderTemplate")
opacitySlider:SetWidth(200)
opacitySlider:SetMinMaxValues(0, 100)
opacitySlider:SetValueStep(5)
opacitySlider:SetPoint("TOPLEFT", opacityLabel, "BOTTOMLEFT", 8, -8)
_G["BuffMeOpacitySliderLow"]:SetText("0%")
_G["BuffMeOpacitySliderHigh"]:SetText("100%")
_G["BuffMeOpacitySliderText"]:SetText("")

local opacityValueText = optContent:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
opacityValueText:SetPoint("LEFT", opacitySlider, "RIGHT", 10, 0)

opacitySlider:SetScript("OnValueChanged", function(self, value)
    value = math.floor(value / 5 + 0.5) * 5
    opacityValueText:SetText(value .. "%")
    if BuffMeDB then
        BuffMeDB.idleOpacity = value / 100
        if BuffMe_ApplyIdleState then BuffMe_ApplyIdleState() end
    end
end)

-- ── Refresh helpers ───────────────────────────────────────────────────────────

local function RefreshAnchorButton()
    if BuffMeDB and BuffMeDB.anchorLocked then
        anchorBtn:SetText("Unlock Anchor")
    else
        anchorBtn:SetText("Lock Anchor")
    end
end

local function RefreshCheckboxes()
    -- Via BuffMe_GetLook (ui.lua) rather than BuffMeDB directly, so this reflects
    -- whichever HUD Edit Mode layout's override (see EditMode.lua) is actually in
    -- effect right now, not just the user's own saved setting underneath it.
    local getLook = BuffMe_GetLook
    showTargetCB:SetChecked(getLook and getLook("showTargetIcon") or (not BuffMeDB or BuffMeDB.showTargetIcon ~= false))
    showSpellCB:SetChecked( getLook and getLook("showSpellIcon")  or (not BuffMeDB or BuffMeDB.showSpellIcon  ~= false))
    showTooltipCB:SetChecked(not BuffMeDB or BuffMeDB.showTooltip ~= false)
    greyWhenIdleCB:SetChecked(BuffMeDB and BuffMeDB.greyWhenIdle or false)
end

-- ── Checkbox click handlers ───────────────────────────────────────────────────

-- Routed through BuffMe_SetLook (ui.lua), not a direct BuffMeDB write, so this
-- checkbox and EditMode.lua's matching "Target Icon"/"Spell Icon" rows can never
-- fight each other: BuffMe_SetLook itself decides whether the change lands in
-- BuffMeDB or becomes the owning HUD layout's own override.
showTargetCB:SetScript("OnClick", function(self)
    if not BuffMeDB then return end
    if BuffMe_SetLook then
        BuffMe_SetLook("showTargetIcon", self:GetChecked() and true or false)
    else
        BuffMeDB.showTargetIcon = self:GetChecked() and true or false
        if BuffMe_UpdateContainerLayout then BuffMe_UpdateContainerLayout() end
        if BuffMe_UpdatePreviewIcons    then BuffMe_UpdatePreviewIcons()    end
    end
end)

showSpellCB:SetScript("OnClick", function(self)
    if not BuffMeDB then return end
    if BuffMe_SetLook then
        BuffMe_SetLook("showSpellIcon", self:GetChecked() and true or false)
    else
        BuffMeDB.showSpellIcon = self:GetChecked() and true or false
        if BuffMe_UpdateContainerLayout then BuffMe_UpdateContainerLayout() end
        if BuffMe_UpdatePreviewIcons    then BuffMe_UpdatePreviewIcons()    end
    end
end)

-- ── Anchor button ─────────────────────────────────────────────────────────────

anchorBtn:SetScript("OnClick", function()
    if not BuffMeDB then return end
    BuffMeDB.anchorLocked = not BuffMeDB.anchorLocked
    RefreshAnchorButton()
    if BuffMe_UpdateLockIcon then BuffMe_UpdateLockIcon() end
end)

-- ── OnShow ────────────────────────────────────────────────────────────────────

panel:SetScript("OnShow", function()
    RefreshCheckboxes()
    RefreshAnchorButton()
    scaleSlider:SetValue(math.floor((BuffMeDB and BuffMeDB.uiScale or 1.0) * 100 + 0.5))
    opacitySlider:SetValue(math.floor((BuffMeDB and BuffMeDB.idleOpacity or 1.0) * 100 + 0.5))
end)

BuffMe_AddOptionsCategory(panel)

-- Exposed for ui.lua's config cogwheel -- InterfaceOptionsFrame_OpenToCategory
-- (the old global) is gone on this client; Settings.OpenToCategory needs the
-- actual category object/ID from registration above, not a name string.
function BuffMe_OpenOptions()
    local category = categoryByName[panel.name]
    -- CONFIRMED (2026-11-29): Settings.OpenToCategory on this client wants the
    -- numeric category ID, not the category object itself -- passing the object
    -- throws "bad argument #1 to 'OpenSettingsPanel' (outside of expected range)"
    -- because it gets used directly as the ID. category:GetID() is the
    -- documented accessor; category.ID is the raw field as a pcall-guarded fallback.
    local categoryID = nil
    if category then
        if category.GetID then
            local ok, id = pcall(category.GetID, category)
            if ok then categoryID = id end
        end
        categoryID = categoryID or category.ID
    end
    if Settings and Settings.OpenToCategory and categoryID then
        Settings.OpenToCategory(categoryID)
    elseif InterfaceOptionsFrame_OpenToCategory then
        InterfaceOptionsFrame_OpenToCategory(panel.name)
    end
end

-- ── Shared scroll-row pool helper ─────────────────────────────────────────────
-- Creates Frame-based rows on demand and reuses them across refreshes.
-- Each row is a fixed-height frame parented to `content` with a text label.
-- Rows carry optional f.tooltipTitle (string) / f.tooltipLines (array of strings), read by
-- the shared OnEnter below. Callers must set both on every refresh (or clear them to nil)
-- since pooled rows are reused by index across refreshes and can switch between a header
-- role (no tooltip) and a member role (tooltip) from one refresh to the next.
local function MakeRowPool(content, rowHeight)
    local pool = {}
    return function(i)
        if not pool[i] then
            local f = CreateFrame("Frame", nil, content)
            f:SetHeight(rowHeight)
            f.text = f:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
            f.text:SetPoint("LEFT", 2, 0)
            f.text:SetPoint("RIGHT", 0, 0)
            f.text:SetJustifyH("LEFT")
            f:EnableMouse(true)
            f:SetScript("OnEnter", function(self)
                if not self.tooltipTitle then return end
                GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                GameTooltip:SetText(self.tooltipTitle, 1, 0.82, 0)
                for _, line in ipairs(self.tooltipLines or {}) do
                    GameTooltip:AddLine(line, 1, 1, 1, true)
                end
                GameTooltip:Show()
            end)
            f:SetScript("OnLeave", function() GameTooltip:Hide() end)
            pool[i] = f
        end
        return pool[i]
    end, pool
end

-- ── SPELL GROUPS sub-panel ─────────────────────────────────────────────────────

local groupsPanel = CreateFrame("Frame", "BuffMeGroupsPanel")
groupsPanel.name   = "Spell Groups"
groupsPanel.parent = "Buff Me"

local gpTitle = groupsPanel:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
gpTitle:SetPoint("TOPLEFT", 16, -16)
gpTitle:SetText("Spell Groups")

local gpDesc = groupsPanel:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
gpDesc:SetPoint("TOPLEFT", gpTitle, "BOTTOMLEFT", 0, -6)
gpDesc:SetText("Spells are organized into mutual-exclusivity groups. If any spell in a group is already active, all others in the group are skipped.")
gpDesc:SetWidth(400)
gpDesc:SetJustifyH("LEFT")

local gpCompactCB = Checkbox("BuffMeGroupsCompactCB", gpDesc, -6, "Compact view",
    "Hide groups that contain only a single spell.", groupsPanel)

local gpScroll = CreateFrame("ScrollFrame", "BuffMeGroupsScroll", groupsPanel, "UIPanelScrollFrameTemplate")
gpScroll:SetPoint("TOPLEFT", gpCompactCB, "BOTTOMLEFT", 2, -10)
gpScroll:SetPoint("BOTTOMRIGHT", groupsPanel, "BOTTOMRIGHT", -28, 8)

local gpContent = CreateFrame("Frame", "BuffMeGroupsContent", gpScroll)
gpContent:SetWidth(390)
gpContent:SetHeight(1)
gpScroll:SetScrollChild(gpContent)

local GetGpRow, gpRowPool = MakeRowPool(gpContent, 16)

-- Header row pool: editable group-name field + OK button, with a tooltip
-- showing sample spells so the user knows what they're renaming.
local function MakeGroupHeaderRowPool(content, rowHeight)
    local pool = {}
    return function(i)
        if not pool[i] then
            local f = CreateFrame("Frame", nil, content)
            f:SetHeight(rowHeight)

            -- InputBoxTemplate's border textures are named $parentLeft/$parentMiddle/
            -- $parentRight in the template XML; an unnamed (nil) EditBox can't resolve
            -- that $parent substitution to a stable per-instance texture, so pooled rows
            -- end up fighting over the same texture objects (one row's Middle texture
            -- renders on top of another's text; others lose theirs and show only the
            -- fixed-width Left/Right endcaps). Give each pooled row a unique name.
            local edit = CreateFrame("EditBox", "BuffMeGroupsEditBox" .. i, f, "InputBoxTemplate")
            edit:SetSize(250, 16)
            edit:SetPoint("LEFT", 4, 0)
            edit:SetAutoFocus(false)
            edit:SetMaxLetters(40)
            f.edit = edit

            local okBtn = CreateFrame("Button", "BuffMeGroupsOkBtn" .. i, f, "UIPanelButtonTemplate")
            okBtn:SetSize(36, 18)
            okBtn:SetText("OK")
            okBtn:SetPoint("LEFT", edit, "RIGHT", 6, 0)
            f.okBtn = okBtn

            local function Commit()
                edit:ClearFocus()
                if f.onCommit then f.onCommit(edit:GetText()) end
            end
            edit:SetScript("OnEnterPressed", Commit)
            okBtn:SetScript("OnClick", Commit)

            edit:SetScript("OnEnter", function(self)
                if not f.tooltipText then return end
                GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                GameTooltip:SetText(f.tooltipTitle or "", 1, 0.82, 0)
                GameTooltip:AddLine(f.tooltipText, 1, 1, 1, true)
                GameTooltip:Show()
            end)
            edit:SetScript("OnLeave", function() GameTooltip:Hide() end)

            pool[i] = f
        end
        return pool[i]
    end, pool
end

local GetGpHeaderRow, gpHeaderRowPool = MakeGroupHeaderRowPool(gpContent, 20)

local function RefreshGroupsPanel()
    if not BuffMeCharDB or not BuffMeCharDB.typeGroupMembers then return end

    -- Collect each unique typeGroup and the spells that belong to it
    local groups = {}
    for tg in pairs(BuffMeCharDB.typeGroupMembers) do
        local spells = {}
        for _, entry in pairs(BuffMeCharDB.spells) do
            local normalAura = BuffMe_NormalizeName(entry.auraName)
            if BuffMeCharDB.auraToTypeGroup[normalAura] == tg then
                table.insert(spells, entry)
            end
        end
        if #spells > 0 then
            table.sort(spells, function(a, b) return a.name < b.name end)
            table.insert(groups, { tg = tg, spells = spells })
        end
    end
    table.sort(groups, function(a, b) return a.tg < b.tg end)

    local rowIdx    = 0
    local headerIdx = 0
    local y         = 0
    local compact   = BuffMeDB and BuffMeDB.compactSpellGroups
    local skipped   = 0

    for _, grp in ipairs(groups) do
        local memberCount = #grp.spells
        if compact and memberCount == 1 then
            skipped = skipped + 1
            -- fall through: do not emit rows for this group
        else
        -- Group header row: editable name field + OK button
        headerIdx = headerIdx + 1
        local hrow = GetGpHeaderRow(headerIdx)
        hrow:ClearAllPoints()
        hrow:SetPoint("TOPLEFT", 0, -y)
        hrow:SetWidth(390)
        hrow:Show()

        local displayName = BuffMe_GetGroupDisplayName(grp.tg)
        hrow.edit:SetText(displayName)
        -- FIXED 2026-12-05 (user report: labels not rendering on load, tooltip showed
        -- the right name but the edit box itself looked empty): a freshly-created or
        -- freshly-reused InputBoxTemplate EditBox's text doesn't reliably redraw on the
        -- very first SetText -- a well-known Blizzard EditBox quirk, not a timing/data
        -- problem (displayName here is the exact same value the tooltip below uses, so
        -- the data was always correct). SetCursorPosition after SetText forces the
        -- scroll/cursor state to recompute, which makes the text actually paint.
        hrow.edit:SetCursorPosition(0)
        if not hrow.countText then
            hrow.countText = hrow:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
            hrow.countText:SetPoint("LEFT", hrow.okBtn, "RIGHT", 8, 0)
        end
        hrow.countText:SetText("(" .. memberCount .. " spell" .. (memberCount ~= 1 and "s" or "") .. ")")

        -- Tooltip: sample spells that belong to this group, so renaming is informed
        local sampleNames = {}
        for i2, sp in ipairs(grp.spells) do
            if i2 > 5 then table.insert(sampleNames, "..."); break end
            table.insert(sampleNames, sp.name)
        end
        hrow.tooltipTitle = displayName
        hrow.tooltipText  = "Contains: " .. table.concat(sampleNames, ", ")

        hrow.onCommit = function(newText)
            newText = newText and newText:match("^%s*(.-)%s*$") or ""
            if not BuffMeDB then return end
            BuffMeDB.typeGroupDisplayNames = BuffMeDB.typeGroupDisplayNames or {}
            if newText == "" or newText == grp.tg then
                BuffMeDB.typeGroupDisplayNames[grp.tg] = nil
            else
                BuffMeDB.typeGroupDisplayNames[grp.tg] = newText
            end
            RefreshGroupsPanel()
        end
        y = y + 22

        -- One row per spell in this group
        for _, sp in ipairs(grp.spells) do
            -- Fetch rank from the API (e.g. "Rank 2"); nil or "" means unranked
            local rankStr
            if type(sp.spellId) == "number" then
                -- Modern spell data has no "rank" concept (removed in the rank/talent
                -- squish) — BuffMe_GetSpellInfoCompat returns nil for it; rankStr simply
                -- stays unset on this client, which the caller already treats as "unranked".
                local _, r = BuffMe_GetSpellInfoCompat(sp.spellId)
                if r and r ~= "" then rankStr = r end
            end

            local flags = {}
            if sp.selfOnly   then table.insert(flags, "self-only")  end
            if sp.isTracking then table.insert(flags, "tracking")   end
            if sp.ineligible then table.insert(flags, "ignored")    end
            if sp.manaOnly   then table.insert(flags, "mana-only")  end
            local suffix = #flags > 0 and ("  [" .. table.concat(flags, ", ") .. "]") or ""

            local displayName = rankStr and (sp.name .. "  (" .. rankStr .. ")") or sp.name

            rowIdx = rowIdx + 1
            row = GetGpRow(rowIdx)
            row:ClearAllPoints()
            row:SetPoint("TOPLEFT", 16, -y)
            row:SetWidth(374)
            row:Show()

            -- "X" button: lets the user manually evict a mis-grouped spell (e.g. "Flash
            -- of Light" ending up in the aura group) back into its own singleton
            -- typeGroup -- see BuffMe_EvictAuraFromGroup (spells.lua). Created lazily on
            -- the pooled row frame itself, not in the shared MakeRowPool factory, since
            -- the Effect Groups panel (egContent) reuses that same factory and doesn't
            -- want a delete button. row.text's own RIGHT anchor (set once in
            -- MakeRowPool) is nudged left every refresh to leave room for it -- cheap
            -- and idempotent, safe to call on every RefreshGroupsPanel pass.
            if not row.deleteBtn then
                local delBtn = CreateFrame("Button", nil, row)
                delBtn:SetSize(14, 14)
                local delText = delBtn:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
                delText:SetPoint("CENTER")
                delText:SetText("x")
                delText:SetTextColor(1, 0.35, 0.35)
                delBtn.text = delText
                delBtn:SetScript("OnEnter", function(self)
                    self.text:SetTextColor(1, 0.65, 0.65)
                    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                    GameTooltip:SetText("Remove from this group", 1, 0.82, 0)
                    GameTooltip:AddLine("Gives this spell back its own group, separate from the others.", 1, 1, 1, true)
                    GameTooltip:Show()
                end)
                delBtn:SetScript("OnLeave", function(self)
                    self.text:SetTextColor(1, 0.35, 0.35)
                    GameTooltip:Hide()
                end)
                row.deleteBtn = delBtn
            end
            row.deleteBtn:ClearAllPoints()
            row.deleteBtn:SetPoint("RIGHT", row, "RIGHT", 0, 0)
            row.deleteBtn:Show()
            row.deleteBtn:SetScript("OnClick", function()
                BuffMe_EvictAuraFromGroup(BuffMe_NormalizeName(sp.auraName))
                RefreshGroupsPanel()
            end)
            row.text:SetPoint("RIGHT", row, "RIGHT", -18, 0)
            row.text:SetText(displayName .. suffix)
            if sp.ineligible then
                row.text:SetTextColor(0.45, 0.45, 0.45)
            else
                row.text:SetTextColor(0.9, 0.9, 0.9)
            end
            row.tooltipTitle = displayName
            if sp.tooltipText then
                local lines = {}
                for line in (sp.tooltipText .. "\n"):gmatch("(.-)\n") do
                    if line ~= "" then table.insert(lines, line) end
                end
                row.tooltipLines = lines
            else
                row.tooltipLines = { "No tooltip captured yet — recast this spell so BuffMe can read its effect." }
            end
            y = y + 14
        end
        y = y + 5  -- gap between groups
        end  -- compact else
    end

    if skipped > 0 then
        rowIdx = rowIdx + 1
        local row = GetGpRow(rowIdx)
        row:ClearAllPoints()
        row:SetPoint("TOPLEFT", 0, -y)
        row:SetWidth(390)
        row:Show()
        if row.deleteBtn then row.deleteBtn:Hide() end
        row.text:SetPoint("RIGHT", row, "RIGHT", 0, 0)
        row.text:SetText(skipped .. " group" .. (skipped ~= 1 and "s" or "") .. " hidden")
        row.text:SetTextColor(0.5, 0.5, 0.5)
        y = y + 14
    end

    -- Hide rows beyond what we used this pass
    for i = rowIdx + 1, #gpRowPool do
        gpRowPool[i]:Hide()
    end
    for i = headerIdx + 1, #gpHeaderRowPool do
        gpHeaderRowPool[i]:Hide()
    end

    gpContent:SetHeight(math.max(y, 1))
end

gpCompactCB:SetScript("OnClick", function(self)
    if not BuffMeDB then return end
    BuffMeDB.compactSpellGroups = self:GetChecked() and true or false
    RefreshGroupsPanel()
end)

groupsPanel:SetScript("OnShow", function()
    gpCompactCB:SetChecked(BuffMeDB and BuffMeDB.compactSpellGroups or false)
    RefreshGroupsPanel()
end)
-- ── IGNORED SPELLS sub-panel ───────────────────────────────────────────────────

local ignorePanel = CreateFrame("Frame", "BuffMeIgnorePanel")
ignorePanel.name   = "Ignored Spells"
ignorePanel.parent = "Buff Me"

local ipTitle = ignorePanel:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
ipTitle:SetPoint("TOPLEFT", 16, -16)
ipTitle:SetText("Ignored Spells")

local ipDesc = ignorePanel:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
ipDesc:SetPoint("TOPLEFT", ipTitle, "BOTTOMLEFT", 0, -6)
ipDesc:SetText("Ignored spells are never suggested. Cast a spell at least once so it is learned, then enter its name below to exclude it permanently.")
ipDesc:SetWidth(400)
ipDesc:SetJustifyH("LEFT")

-- Input bar pinned to the bottom of the panel
local ipInputLabel = ignorePanel:CreateFontString(nil, "ARTWORK", "GameFontNormal")
ipInputLabel:SetPoint("BOTTOMLEFT", ignorePanel, "BOTTOMLEFT", 16, 44)
ipInputLabel:SetText("Spell name:")

local ipInput = CreateFrame("EditBox", "BuffMeIgnoreInput", ignorePanel, "InputBoxTemplate")
ipInput:SetSize(216, 20)
ipInput:SetPoint("LEFT", ipInputLabel, "RIGHT", 8, 0)
ipInput:SetAutoFocus(false)
ipInput:SetMaxLetters(80)

local ipApplyBtn = CreateFrame("Button", "BuffMeIgnoreApply", ignorePanel, "UIPanelButtonTemplate")
ipApplyBtn:SetSize(80, 22)
ipApplyBtn:SetPoint("LEFT", ipInput, "RIGHT", 6, 0)
ipApplyBtn:SetText("Ignore")

local ipFeedback = ignorePanel:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
ipFeedback:SetPoint("TOPLEFT", ipInputLabel, "TOPLEFT", 0, -22)
ipFeedback:SetWidth(380)
ipFeedback:SetJustifyH("LEFT")
ipFeedback:SetTextColor(1, 0.4, 0.4)
ipFeedback:SetText("")

-- Scrollable list of ignored spells (above the input bar)
local ipScroll = CreateFrame("ScrollFrame", "BuffMeIgnoreScroll", ignorePanel, "UIPanelScrollFrameTemplate")
ipScroll:SetPoint("TOPLEFT", ipDesc, "BOTTOMLEFT", 0, -10)
ipScroll:SetPoint("BOTTOMRIGHT", ignorePanel, "BOTTOMRIGHT", -28, 72)

local ipContent = CreateFrame("Frame", "BuffMeIgnoreContent", ipScroll)
ipContent:SetWidth(390)
ipContent:SetHeight(1)
ipScroll:SetScrollChild(ipContent)

-- Ignored rows also carry an Unignore button
local ipRowPool = {}
local function GetIpRow(i)
    if not ipRowPool[i] then
        local f = CreateFrame("Frame", nil, ipContent)
        f:SetHeight(22)
        f.text = f:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
        f.text:SetPoint("LEFT", 2, 0)
        f.text:SetWidth(286)
        f.text:SetJustifyH("LEFT")
        f.unignoreBtn = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
        f.unignoreBtn:SetSize(90, 20)
        f.unignoreBtn:SetPoint("RIGHT", f, "RIGHT", 0, 0)
        f.unignoreBtn:SetText("Unignore")
        ipRowPool[i] = f
    end
    return ipRowPool[i]
end

local function RefreshIgnorePanel()
    if not BuffMeCharDB or not BuffMeCharDB.spells then return end

    local ignored = {}
    for key, entry in pairs(BuffMeCharDB.spells) do
        if entry.ineligible then
            table.insert(ignored, { key = key, entry = entry })
        end
    end
    table.sort(ignored, function(a, b) return a.entry.name < b.entry.name end)

    local y = 0
    for i, item in ipairs(ignored) do
        local row = GetIpRow(i)
        row:ClearAllPoints()
        row:SetPoint("TOPLEFT", 0, -y)
        row:SetWidth(390)
        row:Show()
        row.text:SetText(item.entry.name)
        row.text:SetTextColor(0.9, 0.9, 0.9)
        -- Capture key for the closure
        local entryRef = item.entry
        row.unignoreBtn:SetScript("OnClick", function()
            entryRef.ineligible = nil
            if BuffMe_ForceRefresh then BuffMe_ForceRefresh() end
            ipFeedback:SetText("")
            RefreshIgnorePanel()
        end)
        y = y + 22
    end

    for i = #ignored + 1, #ipRowPool do
        ipRowPool[i]:Hide()
    end

    if #ignored == 0 then
        ipContent:SetHeight(1)
    else
        ipContent:SetHeight(math.max(y, 1))
    end
end

local function ApplyIgnore()
    local name = ipInput:GetText():match("^%s*(.-)%s*$")
    if name == "" then return end
    if not BuffMeCharDB or not BuffMeCharDB.nameToKey then return end

    local key = BuffMeCharDB.nameToKey[name]
    local entry = key and BuffMeCharDB.spells[key]
    if entry then
        entry.ineligible = true
        ipInput:SetText("")
        ipFeedback:SetText("")
        if BuffMe_ForceRefresh then BuffMe_ForceRefresh() end
        RefreshIgnorePanel()
    else
        ipFeedback:SetText("\"" .. name .. "\" not found — cast it first so Buff Me can learn it.")
    end
end

ipApplyBtn:SetScript("OnClick", ApplyIgnore)
ipInput:SetScript("OnEnterPressed", ApplyIgnore)
ipInput:SetScript("OnTextChanged", function() ipFeedback:SetText("") end)

ignorePanel:SetScript("OnShow", function()
    ipFeedback:SetText("")
    RefreshIgnorePanel()
end)
-- ── CANDIDATE MERGES sub-panel ──────────────────────────────────────────────────

local cmPanel = CreateFrame("Frame", "BuffMeCandidateMergesPanel")
cmPanel.name   = "Candidate Merges"
cmPanel.parent = "Buff Me"

local cmTitle = cmPanel:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
cmTitle:SetPoint("TOPLEFT", 16, -16)
cmTitle:SetText("Candidate Merges")

local cmDesc = cmPanel:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
cmDesc:SetPoint("TOPLEFT", cmTitle, "BOTTOMLEFT", 0, -6)
cmDesc:SetText("Detected passively: one buff disappeared the instant another with a matching " ..
    "tooltip appeared on the same person — likely the same effect. Accept to treat them as " ..
    "interchangeable, or Reject to dismiss permanently.")
cmDesc:SetWidth(400)
cmDesc:SetJustifyH("LEFT")

local cmScroll = CreateFrame("ScrollFrame", "BuffMeCandidateMergesScroll", cmPanel, "UIPanelScrollFrameTemplate")
cmScroll:SetPoint("TOPLEFT", cmDesc, "BOTTOMLEFT", 0, -10)
cmScroll:SetPoint("BOTTOMRIGHT", cmPanel, "BOTTOMRIGHT", -28, 8)

local cmContent = CreateFrame("Frame", "BuffMeCandidateMergesContent", cmScroll)
cmContent:SetWidth(390)
cmContent:SetHeight(1)
cmScroll:SetScrollChild(cmContent)

local cmRowPool = {}
local function GetCmRow(i)
    if not cmRowPool[i] then
        local f = CreateFrame("Frame", nil, cmContent)
        f:SetHeight(34)
        f.text = f:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
        f.text:SetPoint("TOPLEFT", 2, 0)
        f.text:SetPoint("RIGHT", 0, 0)
        f.text:SetJustifyH("LEFT")

        f.acceptBtn = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
        f.acceptBtn:SetSize(70, 20)
        f.acceptBtn:SetPoint("TOPLEFT", f.text, "BOTTOMLEFT", 0, -2)
        f.acceptBtn:SetText("Accept")

        f.rejectBtn = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
        f.rejectBtn:SetSize(70, 20)
        f.rejectBtn:SetPoint("LEFT", f.acceptBtn, "RIGHT", 6, 0)
        f.rejectBtn:SetText("Reject")

        cmRowPool[i] = f
    end
    return cmRowPool[i]
end

local function RefreshCandidateMergesPanel()
    if not BuffMeCharDB or not BuffMeCharDB.candidatePairs then return end

    local pairs_ = BuffMeCharDB.candidatePairs
    local y = 0
    for i, p in ipairs(pairs_) do
        local row = GetCmRow(i)
        row:ClearAllPoints()
        row:SetPoint("TOPLEFT", 0, -y)
        row:SetWidth(390)
        row:Show()
        row.text:SetText("\"" .. p.nameA .. "\"  <->  \"" .. p.nameB .. "\"  (seen " ..
            (p.seenCount or 1) .. "x, last on " .. (p.unit or "?") .. ")")
        row.text:SetTextColor(0.9, 0.9, 0.9)

        local key = p.key
        row.acceptBtn:SetScript("OnClick", function()
            BuffMe_AcceptCandidatePair(key)
            RefreshCandidateMergesPanel()
        end)
        row.rejectBtn:SetScript("OnClick", function()
            BuffMe_RejectCandidatePair(key)
            RefreshCandidateMergesPanel()
        end)

        y = y + 38
    end

    for i = #pairs_ + 1, #cmRowPool do
        cmRowPool[i]:Hide()
    end

    cmContent:SetHeight(math.max(y, 1))
end

cmPanel:SetScript("OnShow", RefreshCandidateMergesPanel)
-- ── DIAGNOSTICS sub-panel ────────────────────────────────────────────────────

local diagPanel = CreateFrame("Frame", "BuffMeDiagnosticsPanel")
diagPanel.name   = "Diagnostics"
diagPanel.parent = "Buff Me"

local dpTitle = diagPanel:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
dpTitle:SetPoint("TOPLEFT", 16, -16)
dpTitle:SetText("Diagnostics")

local dpDesc = diagPanel:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
dpDesc:SetPoint("TOPLEFT", dpTitle, "BOTTOMLEFT", 0, -6)
dpDesc:SetWidth(400)
dpDesc:SetJustifyH("LEFT")
dpDesc:SetText("Tools for diagnosing spell learning and buff detection problems. Changes take effect immediately and are saved per character.")

local diagLabel = diagPanel:CreateFontString(nil, "ARTWORK", "GameFontNormal")
diagLabel:SetPoint("TOPLEFT", dpDesc, "BOTTOMLEFT", 0, -16)
diagLabel:SetText("Debug Output")

local diagDesc = diagPanel:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
diagDesc:SetPoint("TOPLEFT", diagLabel, "BOTTOMLEFT", 0, -4)
diagDesc:SetWidth(360)
diagDesc:SetJustifyH("LEFT")
diagDesc:SetText("Print debug messages to chat when spells are learned,\nauras change, or casts are rejected.")

local diagBtn = CreateFrame("Button", "BuffMeDiagToggleButton", diagPanel, "UIPanelButtonTemplate")
diagBtn:SetSize(140, 24)
diagBtn:SetPoint("TOPLEFT", diagDesc, "BOTTOMLEFT", 0, -10)
diagBtn:SetText("Enable Diagnostics")  -- static fallback; RefreshDiagButton corrects it once BuffMeCharDB is known

local clearLogBtn = CreateFrame("Button", "BuffMeClearLogButton", diagPanel, "UIPanelButtonTemplate")
clearLogBtn:SetSize(140, 24)
clearLogBtn:SetPoint("LEFT", diagBtn, "RIGHT", 8, 0)
clearLogBtn:SetText("Clear Log")

local logLabel = diagPanel:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
logLabel:SetPoint("TOPLEFT", diagBtn, "BOTTOMLEFT", 0, -8)
logLabel:SetText("")

local dbLabel = diagPanel:CreateFontString(nil, "ARTWORK", "GameFontNormal")
dbLabel:SetPoint("TOPLEFT", logLabel, "BOTTOMLEFT", 0, -24)
dbLabel:SetText("Spell Database")

local dbDesc = diagPanel:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
dbDesc:SetPoint("TOPLEFT", dbLabel, "BOTTOMLEFT", 0, -4)
dbDesc:SetWidth(360)
dbDesc:SetJustifyH("LEFT")
dbDesc:SetText("Clears all learned spells and exclusivity groups.\nUse if proc-sourced spells were incorrectly registered.")

local learnModeCB = Checkbox("BuffMeLearnModeCB", dbDesc, -10,
    "Learn Mode",
    "When on, BuffMe auto-registers new spells, exclusivity groups, and effect groups " ..
    "as you play. When off, it only ever suggests/matches spells and relationships already " ..
    "in the official database (SpellDB.lua) or previously learned — nothing new is " ..
    "auto-discovered. Safety corrections (self-only, party-only, ineligible) and per-target " ..
    "cast preferences always keep working regardless of this setting.", diagPanel)

learnModeCB:SetScript("OnClick", function(self)
    if not BuffMeDB then return end
    BuffMeDB.learnMode = self:GetChecked() and true or false
    DEFAULT_CHAT_FRAME:AddMessage("|cff00ccff[Buff Me]|r Learn mode " ..
        (BuffMeDB.learnMode and "enabled." or "disabled."))
end)

local resetDBBtn = CreateFrame("Button", "BuffMeResetDBButton", diagPanel, "UIPanelButtonTemplate")
resetDBBtn:SetSize(160, 24)
resetDBBtn:SetPoint("TOPLEFT", learnModeCB, "BOTTOMLEFT", 0, -10)
resetDBBtn:SetText("Reset Spell Database")
resetDBBtn:SetScript("OnClick", function()
    if not BuffMeCharDB then return end
    BuffMe_ResetSpellDB()
    if BuffMe_ForceRefresh then BuffMe_ForceRefresh() end
    DEFAULT_CHAT_FRAME:AddMessage(
        "|cff00ccff[Buff Me]|r Spell database reset. " ..
        "The official baseline (SpellDB.lua) was reloaded" ..
        (BuffMeDB and BuffMeDB.learnMode == false
            and "; enable Learn Mode to re-learn anything beyond it."
            or "; new spells will be re-learned as you cast them."))
end)

local function RefreshDiagButton()
    if BuffMeCharDB and BuffMeCharDB.diagnosticMode then
        diagBtn:SetText("Disable Diagnostics")
    else
        diagBtn:SetText("Enable Diagnostics")
    end
end

local function RefreshLogLabel()
    if BuffMeCharDB and BuffMeCharDB.diagnosticLog then
        logLabel:SetText(#BuffMeCharDB.diagnosticLog .. " entries in log (written to disk on /reload)")
    end
end

clearLogBtn:SetScript("OnClick", function()
    if not BuffMeCharDB then return end
    BuffMeCharDB.diagnosticLog = {}
    DEFAULT_CHAT_FRAME:AddMessage("|cff00ccff[Buff Me]|r Diagnostic log cleared.")
    RefreshLogLabel()
end)

diagBtn:SetScript("OnClick", function()
    if not BuffMeCharDB then return end
    BuffMeCharDB.diagnosticMode = not BuffMeCharDB.diagnosticMode
    RefreshDiagButton()
    if BuffMeCharDB.diagnosticMode then
        DEFAULT_CHAT_FRAME:AddMessage("|cff00ccff[Buff Me]|r Diagnostic mode enabled.")
    else
        DEFAULT_CHAT_FRAME:AddMessage("|cff00ccff[Buff Me]|r Diagnostic mode disabled.")
    end
end)

diagPanel:SetScript("OnShow", function()
    RefreshDiagButton()
    RefreshLogLabel()
    learnModeCB:SetChecked(not BuffMeDB or BuffMeDB.learnMode ~= false)
end)
-- ── EFFECT GROUPS sub-panel ───────────────────────────────────────────────────
-- Shows every tooltip-signature group with all known spell/aura variants and their values.
-- Groups are keyed by normalized tooltip sig; members are sorted strongest first.
-- This lets you see which external buffs (e.g. "Whispers of Y'shaarj") the optimizer
-- recognizes as sharing an effect with one of your spells (e.g. "Grove Instinct").

local egPanel = CreateFrame("Frame", "BuffMeEffectGroupsPanel")
egPanel.name   = "Effect Groups"
egPanel.parent = "Buff Me"

local egTitle = egPanel:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
egTitle:SetPoint("TOPLEFT", 16, -16)
egTitle:SetText("Effect Groups")

local egDesc = egPanel:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
egDesc:SetPoint("TOPLEFT", egTitle, "BOTTOMLEFT", 0, -6)
egDesc:SetText("Effect families identified by tooltip pattern matching. Each group shows all spells and external auras that share the same effect, from any source. The number is the strongest value seen in each tooltip.")
egDesc:SetWidth(400)
egDesc:SetJustifyH("LEFT")

local egCompactCB = Checkbox("BuffMeEffectGroupsCompactCB", egDesc, -6, "Compact view",
    "Hide effect groups that contain only a single member.", egPanel)

local egScroll = CreateFrame("ScrollFrame", "BuffMeEffectGroupsScroll", egPanel, "UIPanelScrollFrameTemplate")
egScroll:SetPoint("TOPLEFT", egCompactCB, "BOTTOMLEFT", 2, -10)
egScroll:SetPoint("BOTTOMRIGHT", egPanel, "BOTTOMRIGHT", -28, 8)

local egContent = CreateFrame("Frame", "BuffMeEffectGroupsContent", egScroll)
egContent:SetWidth(390)
egContent:SetHeight(1)
egScroll:SetScrollChild(egContent)

local GetEgRow, egRowPool = MakeRowPool(egContent, 16)

local function RefreshEffectGroupsPanel()
    if not BuffMeCharDB or not BuffMeCharDB.effectGroups then return end

    -- Build set of castable aura names for colour distinction
    local castableAuras = {}
    if BuffMeCharDB.spells then
        for _, entry in pairs(BuffMeCharDB.spells) do
            castableAuras[BuffMe_NormalizeName(entry.auraName)] = true
        end
    end

    -- Collect all effect groups and sort by typeGroup then sig
    local groups = {}
    for sig, egEntry in pairs(BuffMeCharDB.effectGroups) do
        if next(egEntry.members) then
            table.insert(groups, { sig = sig, tg = egEntry.typeGroup, members = egEntry.members })
        end
    end
    table.sort(groups, function(a, b)
        if a.tg ~= b.tg then return a.tg < b.tg end
        return a.sig < b.sig
    end)

    local rowIdx  = 0
    local y       = 0
    local compact = BuffMeDB and BuffMeDB.compactEffectGroups
    local skipped = 0

    for _, grp in ipairs(groups) do
        -- Build human-readable label from the first component of the sig
        -- Sig lines are joined with "|"; take the first, capitalize it
        local label = grp.sig:match("^([^|]+)") or grp.sig
        label = label:sub(1,1):upper() .. label:sub(2)
        if #label > 60 then label = label:sub(1, 57) .. "..." end

        -- Count members
        local memberCount = 0
        for _ in pairs(grp.members) do memberCount = memberCount + 1 end

        if compact and memberCount == 1 then
            skipped = skipped + 1
        else
        -- Group header
        rowIdx = rowIdx + 1
        local row = GetEgRow(rowIdx)
        row:ClearAllPoints()
        row:SetPoint("TOPLEFT", 0, -y)
        row:SetWidth(390)
        row:Show()
        row.text:SetText(label)
        row.text:SetTextColor(1, 0.82, 0)
        row.tooltipTitle = nil
        row.tooltipLines = nil
        y = y + 17

        -- Sort members alphabetically (value used for ordering intent but not displayed)
        local sorted = {}
        for normalName, data in pairs(grp.members) do
            table.insert(sorted, { normalName = normalName, name = data.name, value = data.value or 0 })
        end
        table.sort(sorted, function(a, b) return a.name < b.name end)

        for _, m in ipairs(sorted) do
            local isCastable = castableAuras[m.normalName]

            rowIdx = rowIdx + 1
            row = GetEgRow(rowIdx)
            row:ClearAllPoints()
            row:SetPoint("TOPLEFT", 16, -y)
            row:SetWidth(374)
            row:Show()
            row.text:SetText(m.name)
            if isCastable then
                row.text:SetTextColor(0.9, 0.9, 0.9)
            else
                row.text:SetTextColor(0.6, 0.8, 1)  -- light blue for external sources
            end
            row.tooltipTitle = m.name
            if isCastable then
                row.tooltipLines = { "Source: You" }
            else
                local sourceClass = BuffMeCharDB.auraSourceClass and BuffMeCharDB.auraSourceClass[m.normalName]
                row.tooltipLines = { "Source: " .. (sourceClass or "Unknown (not yet observed)") }
            end
            y = y + 14
        end
        y = y + 5
        end  -- compact else
    end

    if skipped > 0 then
        rowIdx = rowIdx + 1
        local row = GetEgRow(rowIdx)
        row:ClearAllPoints()
        row:SetPoint("TOPLEFT", 0, -y)
        row:SetWidth(390)
        row:Show()
        row.text:SetText(skipped .. " effect" .. (skipped ~= 1 and "s" or "") .. " hidden")
        row.text:SetTextColor(0.5, 0.5, 0.5)
        y = y + 14
    end

    if rowIdx == 0 then
        rowIdx = 1
        local row = GetEgRow(1)
        row:ClearAllPoints()
        row:SetPoint("TOPLEFT", 0, -y)
        row:SetWidth(390)
        row:Show()
        row.text:SetText("No effect groups learned yet. Cast your buff spells and let Buff Me observe what gets blocked.")
        row.text:SetTextColor(0.6, 0.6, 0.6)
        y = y + 14
    end

    for i = rowIdx + 1, #egRowPool do
        egRowPool[i]:Hide()
    end

    egContent:SetHeight(math.max(y, 1))
end

egCompactCB:SetScript("OnClick", function(self)
    if not BuffMeDB then return end
    BuffMeDB.compactEffectGroups = self:GetChecked() and true or false
    RefreshEffectGroupsPanel()
end)

egPanel:SetScript("OnShow", function()
    egCompactCB:SetChecked(BuffMeDB and BuffMeDB.compactEffectGroups or false)
    RefreshEffectGroupsPanel()
end)
BuffMe_AddOptionsCategory(ignorePanel)
BuffMe_AddOptionsCategory(cmPanel)
BuffMe_AddOptionsCategory(groupsPanel)
BuffMe_AddOptionsCategory(egPanel)
BuffMe_AddOptionsCategory(diagPanel)

-- CONFIRMED (2026-11-29): this client does not reliably fire OnShow for
-- Settings.RegisterCanvasLayoutSubcategory panels (the main "Buff Me" category
-- panel's own checkboxes/buttons showed the same blank-until-clicked symptom).
-- Every OnShow handler above exists purely to call a refresh function once data
-- is available; since OnShow itself can't be trusted here, call each of them
-- once directly after ADDON_LOADED (when BuffMeDB/BuffMeCharDB actually exist)
-- instead of waiting for the panel to be shown. OnShow stays wired for live
-- updates on top of this -- harmless if it never fires, a nice-to-have if it does.
local configLoader = CreateFrame("Frame")
configLoader:RegisterEvent("ADDON_LOADED")
configLoader:SetScript("OnEvent", function(self, event, loadedAddonName)
    if loadedAddonName ~= "BuffMe" then return end
    self:UnregisterEvent("ADDON_LOADED")

    RefreshCheckboxes()
    RefreshAnchorButton()
    gpCompactCB:SetChecked(BuffMeDB and BuffMeDB.compactSpellGroups or false)
    RefreshGroupsPanel()
    ipFeedback:SetText("")
    RefreshIgnorePanel()
    RefreshCandidateMergesPanel()
    RefreshDiagButton()
    RefreshLogLabel()
    learnModeCB:SetChecked(not BuffMeDB or BuffMeDB.learnMode ~= false)
    egCompactCB:SetChecked(BuffMeDB and BuffMeDB.compactEffectGroups or false)
    RefreshEffectGroupsPanel()
end)
