local PARTY_UNITS    = { "player", "party1", "party2", "party3", "party4" }

-- Button state tracking — shared between UpdateBadge, SetCombatState, ApplyIdleState
local inCombat       = false
local lastBadgeCount = 0
local ROW_HEIGHT     = 18
local PANEL_WIDTH    = 280
local FADE_TIME      = CHAT_FRAME_FADE_TIME or 0.5
local BUTTON_HEIGHT  = 30
local TITLE_HEIGHT   = 16
local ICON_STEP      = 30   -- 28px icon + 2px gap
local BTN_WIDTH      = 90
local ICON_MARGIN    = 2    -- left margin when any icon is shown

-- ── Container: encloses both title tab and button ─────────────────────────────
-- Sized to cover the full hover area so IsMouseOver() stays true while the
-- mouse travels between the button and the title tab above it.

local container = CreateFrame("Frame", "BuffMeContainer", UIParent)
container:SetWidth(BTN_WIDTH + 2 * ICON_STEP + ICON_MARGIN)  -- both icons shown by default
container:SetHeight(TITLE_HEIGHT + BUTTON_HEIGHT)  -- 46
container:SetMovable(true)
container:EnableMouse(true)
container:RegisterForDrag("LeftButton")
-- Anchor so the button portion sits at the same screen position as before
container:SetPoint("BOTTOM", UIParent, "CENTER", 0, -215)

-- ── Title tab (alpha 0; fades in on hover — mirrors StopwatchTabFrame) ────────

-- "BackdropTemplate" is required on this client -- SetBackdrop/SetBackdropColor/
-- SetBackdropBorderColor moved off the base Frame API into BackdropTemplateMixin years
-- before this client existed; a plain CreateFrame("Frame", ...) has no SetBackdrop
-- method at all (confirmed in-game: "attempt to call a nil value" at the SetBackdrop
-- call site, not at frame creation -- the frame exists, the method just isn't there).
local titleTab = CreateFrame("Frame", "BuffMeTitleTab", container, "BackdropTemplate")
titleTab:SetHeight(TITLE_HEIGHT)
titleTab:SetPoint("TOPLEFT",  container, "TOPLEFT",  0, 0)
titleTab:SetPoint("TOPRIGHT", container, "TOPRIGHT", 0, 0)
titleTab:SetAlpha(0)
titleTab:SetBackdrop({
    bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
    tile = true, tileSize = 8,
})
titleTab:SetBackdropColor(0, 0, 0, 0.7)

local titleText = titleTab:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
titleText:SetPoint("TOPLEFT",     titleTab, "TOPLEFT",     4,   0)
titleText:SetPoint("BOTTOMRIGHT", titleTab, "BOTTOMRIGHT", -30, 0)
titleText:SetJustifyH("LEFT")
titleText:SetText("Buff Me")
titleText:SetTextColor(1, 0.82, 0)

-- ── Title bar icon buttons ────────────────────────────────────────────────────
-- Lock/unlock toggle — right side of title bar
local lockIcon = CreateFrame("Button", "BuffMeLockIcon", titleTab)
lockIcon:SetSize(12, 12)
lockIcon:SetPoint("TOPRIGHT", titleTab, "TOPRIGHT", -16, -2)
lockIcon:SetNormalTexture("Interface\\GLUES\\CharacterSelect\\Glues-AddOn-Icons")
lockIcon:SetHighlightTexture("Interface\\GLUES\\CharacterSelect\\Glues-AddOn-Icons")
lockIcon:SetPushedTexture("Interface\\GLUES\\CharacterSelect\\Glues-AddOn-Icons")
lockIcon:GetHighlightTexture():SetAlpha(0.5)

lockIcon:SetScript("OnClick", function()
    if not BuffMeDB then return end
    BuffMeDB.anchorLocked = not BuffMeDB.anchorLocked
    BuffMe_UpdateLockIcon()
end)
lockIcon:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:SetText(BuffMeDB and BuffMeDB.anchorLocked and "Unlock Anchor" or "Lock Anchor", 1, 1, 1)
    GameTooltip:Show()
end)
lockIcon:SetScript("OnLeave", function() GameTooltip:Hide() end)

-- Config button — opens Interface > AddOns > Buff Me
local configIcon = CreateFrame("Button", "BuffMeConfigIcon", titleTab)
configIcon:SetSize(12, 12)
configIcon:SetPoint("TOPRIGHT", titleTab, "TOPRIGHT", -2, -2)
configIcon:SetNormalTexture("Interface\\Buttons\\UI-OptionsButton")
configIcon:SetHighlightTexture("Interface\\Buttons\\UI-OptionsButton")
configIcon:SetPushedTexture("Interface\\Buttons\\UI-OptionsButton")
configIcon:GetHighlightTexture():SetAlpha(0.5)

configIcon:SetScript("OnClick", function()
    -- InterfaceOptionsFrame_OpenToCategory is gone on this client (Settings API
    -- rebuild) -- BuffMe_OpenOptions (config.lua) holds the real category object
    -- Settings.OpenToCategory needs, which a bare name string can't provide.
    if BuffMe_OpenOptions then
        BuffMe_OpenOptions()
    end
end)
configIcon:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:SetText("Buff Me Options", 1, 1, 1)
    GameTooltip:Show()
end)
configIcon:SetScript("OnLeave", function() GameTooltip:Hide() end)

-- ── Pending-cast preview icons ────────────────────────────────────────────────
-- Left icon: portrait of the unit about to be buffed.
-- Right icon: spell icon for the spell about to be cast.
-- Both updated by BuffMe_UpdatePreviewIcons() on each UI refresh.

local pendingSpellId  = nil
local pendingUnit     = nil
local lastLayoutState = nil   -- cached (showTarget*2 + showSpell) to skip redundant layout work

local function CreatePreviewIcon(name)
    local f = CreateFrame("Frame", name, container, "BackdropTemplate")
    f:SetSize(28, 28)
    f:SetBackdrop({
        bgFile   = "Interface\\Buttons\\WHITE8x8",
        edgeFile = "Interface\\Buttons\\WHITE8x8",
        tile = true, tileSize = 8, edgeSize = 1,
        insets = { left = 1, right = 1, top = 1, bottom = 1 },
    })
    f:SetBackdropColor(0, 0, 0, 1)
    f:SetBackdropBorderColor(0.4, 0.4, 0.4, 1)
    f:EnableMouse(true)
    f:Hide()

    local tex = f:CreateTexture(nil, "ARTWORK")
    tex:SetPoint("TOPLEFT",     f, "TOPLEFT",     1, -1)
    tex:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -1,  1)

    return f, tex
end

local targetIcon, targetPortrait = CreatePreviewIcon("BuffMeTargetIcon")
targetIcon:SetPoint("BOTTOMLEFT", container, "BOTTOMLEFT", 2, 1)
targetIcon:SetScript("OnEnter", function(self)
    if not pendingUnit or not BuffMe_SafeBool(UnitExists(pendingUnit)) then return end
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:SetUnit(pendingUnit)
    GameTooltip:Show()
end)
targetIcon:SetScript("OnLeave", function() GameTooltip:Hide() end)

local spellIcon, spellTexture = CreatePreviewIcon("BuffMeSpellIcon")
spellIcon:SetPoint("BOTTOMLEFT", container, "BOTTOMLEFT", 32, 1)  -- 2+28+2
spellIcon:SetScript("OnEnter", function(self)
    if not pendingSpellId then return end
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    if type(pendingSpellId) == "number" then
        GameTooltip:SetHyperlink("spell:" .. pendingSpellId)
    else
        local entry = BuffMe_GetSpell(pendingSpellId)
        if entry then GameTooltip:SetText(entry.name, 1, 1, 1) end
    end
    GameTooltip:AddLine("Right-click to ignore this spell", 0.7, 0.7, 0.7)
    GameTooltip:Show()
end)
spellIcon:SetScript("OnLeave", function() GameTooltip:Hide() end)
spellIcon:SetScript("OnMouseUp", function(self, button)
    if button ~= "RightButton" or not pendingSpellId then return end
    BuffMe_MarkIneligible(pendingSpellId, "manual")
    if BuffMe_ForceRefresh then BuffMe_ForceRefresh() end
end)

-- ── Main button (inside container, bottom portion) ────────────────────────────

-- CONFIRMED (2026-11-29): combining SecureActionButtonTemplate with a second template
-- that defines its own OnClick (UIPanelButtonTemplate did) is a documented anti-pattern --
-- every addon that reliably click-casts via secure attributes (Clique, WeakAuras, VuhDo)
-- uses a bare SecureActionButtonTemplate-only frame for the actual click target. Confirmed
-- in-game that PreClick ran and SetAttribute landed correctly (both name- and ID-based
-- "spell" values) yet the native protected dispatch never fired, with no error either
-- time -- pointing at the template combination itself rather than the attribute values.
-- BackdropTemplate replaces UIPanelButtonTemplate for the border/background look;
-- :SetText works on any bare Button regardless of template (core Button widget API).
local mainButton = CreateFrame("Button", "BuffMeButton", container, "SecureActionButtonTemplate,BackdropTemplate")
mainButton:SetHeight(BUTTON_HEIGHT)
mainButton:SetWidth(90)
mainButton:SetPoint("BOTTOMRIGHT", container, "BOTTOMRIGHT", 0, 0)
-- CONFIRMED (2026-11-29) via ForeverOneButton reference code + public Blizzard docs
-- (Warcraft Wiki "SecureActionButtonTemplate"/"CVar ActionButtonUseKeyDown", and the
-- WoWUIBugs tracker): since Dragonflight, the ActionButtonUseKeyDown CVar forces secure
-- buttons to dispatch the protected action on ONE specific edge (down by default) even
-- when both are registered -- a button registered for only the other edge (we had only
-- "LeftButtonUp"/"RightButtonUp") never receives that dispatch at all, silently, no
-- error. Fix: register both edges and explicitly set the per-button "useOnKeyDown"
-- attribute (supported since 11.1.5) so this button always dispatches correctly
-- regardless of the CVar's current value -- matches ForeverOneButton's Grid.lua exactly.
local function GetActionButtonUseKeyDown()
    if type(GetCVarBool) ~= "function" then return false end
    local ok, value = pcall(GetCVarBool, "ActionButtonUseKeyDown")
    return ok and value == true
end
local useKeyDown = GetActionButtonUseKeyDown()
mainButton:RegisterForClicks("AnyDown", "AnyUp")
mainButton:SetAttribute("useOnKeyDown", useKeyDown)
mainButton:SetText("Buff Me!")

-- Logged to SavedVariables, not just computed once at load, deliberately: ui.lua's
-- top-level code runs BEFORE this session's real BuffMeCharDB is restored (confirmed
-- SavedVariables-timing gotcha, see WaylaidCrateCosts' fix for the general pattern) --
-- writing here would just get overwritten. PreClick below runs long after that, so it's
-- the safe place to persist this proof.
local function LogCastButtonDiagnostic(line)
    if not BuffMeCharDB then return end
    BuffMeCharDB.castButtonDiagnostics = BuffMeCharDB.castButtonDiagnostics or {}
    table.insert(BuffMeCharDB.castButtonDiagnostics, date("%H:%M:%S") .. "  " .. line)
    while #BuffMeCharDB.castButtonDiagnostics > 100 do
        table.remove(BuffMeCharDB.castButtonDiagnostics, 1)
    end
end
mainButton:SetNormalFontObject(GameFontNormal)
mainButton:SetHighlightFontObject(GameFontHighlight)
mainButton:SetDisabledFontObject(GameFontDisable)
if mainButton.SetBackdrop then
    mainButton:SetBackdrop({
        bgFile = "Interface\\Buttons\\WHITE8X8",
        edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
        edgeSize = 10,
        insets = { left = 2, right = 2, top = 2, bottom = 2 },
    })
    mainButton:SetBackdropColor(0.1, 0.1, 0.1, 0.9)
    mainButton:SetBackdropBorderColor(0.6, 0.6, 0.6, 1)
end
mainButton:SetScript("OnEnter", function(self) if self:IsEnabled() then self:SetBackdropColor(0.2, 0.2, 0.2, 0.9) end end)
mainButton:SetScript("OnLeave", function(self) self:SetBackdropColor(0.1, 0.1, 0.1, 0.9) end)

-- Badge: missing buff count (child of button so it sits at the button's corner)
local badge = mainButton:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
badge:SetPoint("TOPRIGHT", mainButton, "TOPRIGHT", 4, 4)
badge:SetTextColor(1, 0.2, 0.2, 1)
badge:Hide()

-- ── Hover detection (mirrors StopwatchFrame_OnUpdate) ────────────────────────

container.prevMouseIsOver = false

local function OnUpdateHover(self)
    if self.prevMouseIsOver then
        if not self:IsMouseOver() then
            UIFrameFadeOut(titleTab, FADE_TIME)
            self.prevMouseIsOver = false
        end
    else
        if self:IsMouseOver() then
            UIFrameFadeIn(titleTab, FADE_TIME)
            self.prevMouseIsOver = true
        end
    end
end

container:SetScript("OnUpdate", OnUpdateHover)

-- Reset on hide (mirrors StopwatchFrame_OnHide)
container:SetScript("OnHide", function(self)
    UIFrameFadeRemoveFrame(titleTab)
    titleTab:SetAlpha(0)
    self.prevMouseIsOver = false
end)

-- ── Drag handling ─────────────────────────────────────────────────────────────
-- Both the container (title area) and the button (button area) can initiate a
-- drag; both move the container.

-- Pause hover detection while mouse is held (mirrors StopwatchFrame_OnMouseDown/Up)
local function pauseHover()  container:SetScript("OnUpdate", nil)           end
local function resumeHover() container:SetScript("OnUpdate", OnUpdateHover) end

-- Drag: only the container (title area) initiates movement; no shift required
container:SetScript("OnDragStart", function(self)
    if BuffMeDB and BuffMeDB.anchorLocked then return end
    self:StartMoving()
end)
container:SetScript("OnDragStop", function(self)
    self:StopMovingOrSizing()
    resumeHover()  -- mirrors StopwatchFrame_OnDragStop calling OnMouseUp
end)
container:SetScript("OnMouseDown", pauseHover)
container:SetScript("OnMouseUp",   resumeHover)

-- Button: clicks only; pause/resume hover during press, no drag.
-- HookScript (not SetScript) avoids tainting the SecureActionButtonTemplate frame.
mainButton:HookScript("OnMouseDown", function(self) pauseHover() end)
mainButton:HookScript("OnMouseUp",   function(self) resumeHover() end)

mainButton:HookScript("OnEnter", function(self)
    if not (BuffMeDB and BuffMeDB.showTooltip) then return end
    if not pendingSpellId or not pendingUnit then return end
    local spellName
    if type(pendingSpellId) == "number" then
        spellName = BuffMe_GetSpellInfoCompat(pendingSpellId)
    else
        local entry = BuffMe_GetSpell(pendingSpellId)
        if entry then spellName = entry.name end
    end
    local targetName = UnitName(pendingUnit)
    if not spellName or not targetName then return end

    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:SetText("Cast " .. spellName, 1, 1, 1)
    GameTooltip:AddLine("on " .. targetName, 0.8, 0.8, 0.8)
    if lastBadgeCount > 1 then
        local more = lastBadgeCount - 1
        GameTooltip:AddLine(more .. " more buff" .. (more ~= 1 and "s" or "") .. " to apply", 0.8, 0.8, 0.8)
    end
    if mainButton:IsEnabled() then
        GameTooltip:AddLine("Right-click for party details", 0.5, 0.5, 0.5)
    end
    GameTooltip:Show()
end)
mainButton:HookScript("OnLeave", function(self)
    GameTooltip:Hide()
end)

-- ── Button clicks ─────────────────────────────────────────────────────────────
-- PreClick runs before the SecureActionButtonTemplate's native handler.
-- It determines the spell and sets type/spell/unit attributes so the secure
-- template can cast without ever calling the restricted CastSpellByName API.
-- PostClick handles right-click (panel) since that has no secure action.

-- CONFIRMED (2026-11-29): ForeverOneButton (a confirmed-working secure-cast addon on
-- this exact client -- Panel/Actions.lua) uses the INDEXED "type1" attribute, not the
-- bare "type" we were using, and registers multiple click types ("AnyDown","AnyUp")
-- same as we do (Left+Right). Bare "type" with more than one click type registered is
-- a known ambiguous case in Blizzard's secure dispatch -- apparently tolerated as a
-- loose fallback elsewhere but not honored on this stricter client. "spell"/"unit"
-- stay unindexed (confirmed from the same reference: only "type" gets indexed).
mainButton:SetScript("PreClick", function(self, mouseButton, down)
    -- Every invocation gets logged BEFORE any early return, including the (mouseButton,
    -- down) pair -- this is the proof that AnyDown+AnyUp registration is actually
    -- delivering both edges now (previously only ever saw one Up-edge call per click).
    LogCastButtonDiagnostic(("PreClick fired: mouseButton=%s down=%s useOnKeyDown=%s"):format(
        tostring(mouseButton), tostring(down), tostring(self:GetAttribute("useOnKeyDown"))))

    if mouseButton == "RightButton" then
        self:SetAttribute("type1", "")  -- suppress secure action; PostClick shows panel
        return
    end
    local spellIdentifier, targetUnit = BuffMe_PrepareCast()
    if not spellIdentifier then
        self:SetAttribute("type1", "")  -- nothing to cast
        LogCastButtonDiagnostic("PreClick: nothing to cast (BuffMe_PrepareCast returned nil)")
        return
    end
    self:SetAttribute("type1", "spell")
    self:SetAttribute("spell", spellIdentifier)
    self:SetAttribute("unit", targetUnit)
    LogCastButtonDiagnostic(("Attributes set: type1=%s spell=%s unit=%s"):format(
        tostring(self:GetAttribute("type1")), tostring(self:GetAttribute("spell")), tostring(self:GetAttribute("unit"))))
end)

-- PostClick is not reliably fired by Ascension's secure button implementation.
-- OnMouseUp fires for any mouse button on any enabled frame, so use that instead.
mainButton:HookScript("OnMouseUp", function(self, button)
    if button == "RightButton" then
        BuffMe_TogglePanel()
    end
end)

-- ── Expanded party panel ──────────────────────────────────────────────────────

local panel = CreateFrame("Frame", "BuffMePanel", UIParent, "BackdropTemplate")
panel:SetWidth(PANEL_WIDTH)
panel:SetPoint("BOTTOM", container, "TOP", 0, 4)
panel:Hide()
panel:SetFrameStrata("HIGH")
panel:SetBackdrop({
    bgFile   = "Interface\\DialogFrame\\UI-DialogBox-Background",
    edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
    tile = true, tileSize = 32, edgeSize = 24,
    insets = { left = 6, right = 6, top = 6, bottom = 6 },
})

local panelTitle = panel:CreateFontString(nil, "OVERLAY", "GameFontNormal")
panelTitle:SetPoint("TOP", panel, "TOP", 0, -10)
panelTitle:SetText("Buff Me - Party Status")

local rows = {}
for i = 1, 5 do
    local row = panel:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    row:SetWidth(PANEL_WIDTH - 24)
    row:SetJustifyH("LEFT")
    row:SetPoint("TOPLEFT", panel, "TOPLEFT", 12, -28 - (i - 1) * ROW_HEIGHT)
    row:Hide()
    rows[i] = row
end

-- ── Idle / opacity state ──────────────────────────────────────────────────────
-- Called whenever button active-state may have changed (badge update, combat toggle,
-- or config change). Applies the idleOpacity alpha to the whole container when the
-- button is in any inactive state (in combat, or nothing to buff + greyWhenIdle).

local function ApplyContainerAlpha()
    if not BuffMeDB then return end
    local inactive = inCombat or lastBadgeCount == 0
    container:SetAlpha(inactive and (BuffMeDB.idleOpacity or 1.0) or 1.0)
end

-- ── Public API ────────────────────────────────────────────────────────────────

function BuffMe_UpdateBadge()
    if not BuffMeCharDB then return end
    -- Entirely idle during combat by design (see BuffMe.lua's UNIT_AURA handler) --
    -- BuffMe_CountMissingBuffs reads buffs via the same compat shim that hits this
    -- client's combat-time Secret Value wall, and the button is already disabled/
    -- showing "In Combat" via SetCombatState, so there's nothing useful to compute
    -- here anyway. Leaves the badge/button exactly as SetCombatState already set them.
    if inCombat then return end
    local count = BuffMe_CountMissingBuffs()
    lastBadgeCount = count
    if count > 0 then
        badge:SetText(tostring(count))
        badge:Show()
    else
        badge:SetText("")
        badge:Hide()
    end
    -- Update idle grey state when not in combat (combat state is owned by SetCombatState)
    if not inCombat then
        if count > 0 or not (BuffMeDB and BuffMeDB.greyWhenIdle) then
            mainButton:Enable()
            mainButton:SetText("Buff Me!")
        else
            mainButton:Disable()
            mainButton:SetText("All Buffed!")
        end
    end
    ApplyContainerAlpha()
end

-- Reposition icons and resize the container based on showTargetIcon / showSpellIcon flags.
-- Skips work when nothing has changed (compares against lastLayoutState).
function BuffMe_UpdateContainerLayout()
    if not BuffMeDB then return end
    local showT = BuffMeDB.showTargetIcon ~= false
    local showS = BuffMeDB.showSpellIcon  ~= false
    local state = (showT and 2 or 0) + (showS and 1 or 0)
    if state == lastLayoutState then return end
    lastLayoutState = state

    local offset = ICON_MARGIN
    if showT then
        targetIcon:ClearAllPoints()
        targetIcon:SetPoint("BOTTOMLEFT", container, "BOTTOMLEFT", offset, 1)
        offset = offset + ICON_STEP
    else
        targetIcon:Hide()
    end

    if showS then
        spellIcon:ClearAllPoints()
        spellIcon:SetPoint("BOTTOMLEFT", container, "BOTTOMLEFT", offset, 1)
    else
        spellIcon:Hide()
    end

    local iconCount = (showT and 1 or 0) + (showS and 1 or 0)
    container:SetWidth(BTN_WIDTH + iconCount * ICON_STEP + (iconCount > 0 and ICON_MARGIN or 0))
end

function BuffMe_UpdatePreviewIcons()
    if not BuffMeDB then
        targetIcon:Hide()
        spellIcon:Hide()
        return
    end
    -- Entirely idle during combat by design — BuffMe_GetNextCast ultimately reads
    -- buffs via the same compat shim BuffMe_UpdateBadge is guarded against above, and
    -- there's no pending cast to preview anyway while the button itself is disabled.
    if inCombat then
        targetIcon:Hide()
        spellIcon:Hide()
        return
    end

    local showT = BuffMeDB.showTargetIcon ~= false
    local showS = BuffMeDB.showSpellIcon  ~= false

    local spellId, unit = BuffMe_GetNextCast()
    pendingSpellId = spellId
    pendingUnit    = unit

    if spellId and unit and BuffMe_SafeBool(UnitExists(unit)) then
        if showT then
            SetPortraitTexture(targetPortrait, unit)
            targetIcon:Show()
        end
        if showS then
            local _, _, icon
            if type(spellId) == "number" then
                _, _, icon = BuffMe_GetSpellInfoCompat(spellId)
            else
                local entry = BuffMe_GetSpell(spellId)
                if entry then _, _, icon = BuffMe_GetSpellInfoCompat(entry.name) end
            end
            if icon then
                spellTexture:SetTexture(icon)
                spellTexture:SetTexCoord(0.08, 0.92, 0.08, 0.92)
                spellIcon:Show()
            end
        end
    else
        pendingSpellId = nil
        pendingUnit    = nil
        targetIcon:Hide()
        spellIcon:Hide()
    end
end

function BuffMe_RefreshPanel()
    if not panel:IsShown() or not BuffMeCharDB then return end
    -- Entirely idle during combat by design — this panel reads every party member's
    -- buffs directly via BuffMe_UnitBuffCompat, the same call this client blocks as a
    -- Secret Value while in combat. Leaves whatever the panel last showed pre-combat
    -- on screen rather than erroring or showing a stale/partial refresh mid-fight.
    if inCombat then return end

    local providers = BuffMe_GetProviderTypeGroups()
    local rowIdx    = 0

    for _, unit in ipairs(PARTY_UNITS) do
        if UnitExists(unit) then
            rowIdx = rowIdx + 1
            local row  = rows[rowIdx]
            local name = UnitName(unit) or unit

            local unitAuras = {}
            local i = 1
            while true do
                local buffName = BuffMe_UnitBuffCompat(unit, i)
                if not buffName then break end
                local normalName = BuffMe_NormalizeName(buffName)
                local typeGroup  = BuffMeCharDB.auraToTypeGroup[normalName] or normalName
                unitAuras[typeGroup] = true
                i = i + 1
            end

            local missing = 0
            for tg in pairs(providers) do
                if not unitAuras[tg] then missing = missing + 1 end
            end

            local color  = missing == 0 and "|cff44ff44" or "|cffff4444"
            local status = missing == 0 and "Buffed" or (missing .. " missing")
            row:SetText(color .. name .. "|r  -  " .. status)
            row:Show()
        end
    end

    for i = rowIdx + 1, 5 do
        rows[i]:Hide()
    end

    local height = 28 + rowIdx * ROW_HEIGHT + 12
    panel:SetHeight(math.max(60, height))
end

function BuffMe_TogglePanel()
    if panel:IsShown() then
        panel:Hide()
    else
        BuffMe_RefreshPanel()
        panel:Show()
    end
end

-- Sync the lock icon texcoords to the current anchorLocked state
function BuffMe_UpdateLockIcon()
    if not BuffMeDB then return end
    -- Glues-AddOn-Icons sprite: left quarter = locked, second quarter = unlocked
    local l, r = BuffMeDB.anchorLocked and 0 or 0.25,
                  BuffMeDB.anchorLocked and 0.25 or 0.5
    lockIcon:GetNormalTexture():SetTexCoord(l, r, 0, 1)
    lockIcon:GetHighlightTexture():SetTexCoord(l, r, 0, 1)
    lockIcon:GetPushedTexture():SetTexCoord(l, r, 0, 1)
end

function BuffMe_ResetPosition()
    container:ClearAllPoints()
    container:SetPoint("BOTTOM", UIParent, "CENTER", 0, -215)
end

function BuffMe_ApplyScale(scale)
    container:SetScale(scale or 1.0)
end

function BuffMe_SetCombatState(combat)
    inCombat = combat
    if combat then
        mainButton:Disable()
        mainButton:SetText("In Combat")
        targetIcon:Hide()
        spellIcon:Hide()
    else
        mainButton:Enable()
        mainButton:SetText("Buff Me!")
    end
    ApplyContainerAlpha()
end

-- Called by config when greyWhenIdle or idleOpacity change, so the button
-- immediately reflects the new settings without waiting for the next rescan.
function BuffMe_ApplyIdleState()
    ApplyContainerAlpha()
    if not inCombat then
        if lastBadgeCount > 0 or not (BuffMeDB and BuffMeDB.greyWhenIdle) then
            mainButton:Enable()
            mainButton:SetText("Buff Me!")
        else
            mainButton:Disable()
            mainButton:SetText("All Buffed!")
        end
    end
end

-- ── Clique hover-cast button ──────────────────────────────────────────────────
-- Invisible secure button. Clique users bind "/click BuffMeHoverButton" to a
-- key or mouse button via the "Register with Clique" button in config; pressing
-- that binding while hovering any Clique-registered unit frame casts the best
-- available buff on that unit. The frame is never shown — /click in macros works
-- on hidden frames by frame name.

local hoverButton = CreateFrame("Button", "BuffMeHoverButton", UIParent,
    "SecureActionButtonTemplate")
hoverButton:SetSize(1, 1)
hoverButton:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
-- Same ActionButtonUseKeyDown fix as mainButton above.
hoverButton:RegisterForClicks("AnyDown", "AnyUp")
hoverButton:SetAttribute("useOnKeyDown", GetActionButtonUseKeyDown())

-- Same "type" -> "type1" fix as mainButton above -- "AnyUp" registers multiple click
-- types, which needs the indexed attribute on this client (confirmed via ForeverOneButton).
hoverButton:SetScript("PreClick", function(self, mouseButton, down)
    if InCombatLockdown() then
        self:SetAttribute("type1", "")
        return
    end
    if not BuffMe_SafeBool(UnitExists("mouseover")) or not BuffMe_SafeBool(UnitIsFriend("player", "mouseover")) then
        self:SetAttribute("type1", "")
        return
    end
    local spellId, spellEntry = BuffMe_GetBestCastForUnit("mouseover")
    if not spellId or not spellEntry then
        self:SetAttribute("type1", "")
        return
    end
    -- CONFIRMED (2026-11-29): the "spell" secure attribute should get the numeric
    -- spellId directly, not a name string -- see BuffMe_PrepareCast's comment in
    -- BuffMe.lua for why (name-based resolution silently didn't cast on this client;
    -- every other API here is ID-first). Falls back to name only for synthetic
    -- no-ID entries, same as the main button.
    local spellIdentifier = (type(spellId) == "number" and spellId) or spellEntry.name
    if not spellIdentifier then
        self:SetAttribute("type1", "")
        return
    end
    -- Group-cast spells ("Greater" auras) always cast on "player" and reject any other
    -- target, even though BuffMe_GetBestCastForUnit evaluated the gap on "mouseover".
    self:SetAttribute("type1", "spell")
    self:SetAttribute("spell", spellIdentifier)
    self:SetAttribute("unit",  spellEntry.groupCast and "player" or "mouseover")
end)
