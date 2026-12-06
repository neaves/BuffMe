-- EditMode.lua
-- Makes the Buff Me button part of Blizzard's HUD Edit Mode, via LibLayoutSettings-1.0
-- -- the same library InFlight (also installed in this AddOns folder) uses, confirmed
-- to already show up correctly in Edit Mode on this client. Embedding our own copy
-- here (Libs\LibLayoutSettings\) rather than depending on InFlight being installed --
-- LibStub de-duplicates to the newest copy of the library automatically if both
-- addons are present, same as any other shared Ace-style library.
--
-- Position and the four requested settings (Height, Width, Font Size, Target Icon,
-- Spell Icon) can each belong to one HUD layout at a time, or to the user's own
-- BuffMeDB settings shared by every layout that doesn't claim the button -- see the
-- `look`/BuffMeDB split in ui.lua (BuffMe_GetLook/BuffMe_SetLook/BuffMe_SetLookOverride/
-- BuffMe_ClearLookOverrides), which this file is just the library glue for.

local LLS = LibStub("LibLayoutSettings-1.0", true)

-- Whether a HUD layout currently owns the button -- ui.lua's BuffMe_SetLook/
-- BuffMe_EditPosition check this to decide whether a change lands in BuffMeDB
-- (unmanaged) or becomes that layout's own override (managed). False with no error
-- if InFlight/LibLayoutSettings never loaded (LLS nil) or this client predates Edit
-- Mode (LLS:IsSupported() false) -- BuffMe behaves exactly as it did before this file
-- existed in either case.
function BuffMe_EditMode_Owns()
    return LLS ~= nil and LLS:IsSupported() and (LLS:IsManaged("BuffMeButton") or LLS:IsEditing())
end

-- Deferred to BuffMe.lua's ADDON_LOADED handler (after BuffMe_InitDB), never called
-- at this file's own top level -- BuffMeDB there is still the file-load-time
-- placeholder, not the real restored SavedVariables table this client swaps in right
-- before ADDON_LOADED fires (see the wow-forever-addon-dev skill's SavedVariables-
-- timing entry). info.storage has to be the REAL table or every layout's saved look
-- silently targets a table nothing else ever reads again.
function BuffMe_SetupEditMode()
    if not LLS or not LLS:IsSupported() then
        return
    end

    BuffMeDB.editModeLayouts = BuffMeDB.editModeLayouts or {}

    local settings = {
        -- First, because it decides what every row below changes. Greyed out by the
        -- library itself on a preset layout, where nothing can be given the button.
        { type = "layoutSpecific", name = "Layout Specific",
            tooltip = function()
                local layoutName = LLS:GetActiveLayoutName() or ""
                return "While on, the HUD layout \"" .. layoutName .. "\" keeps its own " ..
                    "position and look for the Buff Me button, separate from every other " ..
                    "layout. While off, the button wears your regular Buff Me options " ..
                    "(Interface > AddOns > Buff Me) no matter which layout is active."
            end },

        { type = "separator" },

        { key = "buttonHeight", name = "Height",    type = "slider", minValue = 20, maxValue = 60,
            stepSize = 1, tooltip = "How tall the Buff Me button is." },
        { key = "buttonWidth",  name = "Width",     type = "slider", minValue = 50, maxValue = 200,
            stepSize = 5, tooltip = "How wide the Buff Me button is." },
        { key = "fontSize",     name = "Font Size", type = "slider", minValue = 8,  maxValue = 24,
            stepSize = 1, tooltip = "The size of the button's own label text." },

        { type = "separator" },

        { key = "showTargetIcon", name = "Target Icon", type = "checkbox",
            tooltip = "Show the portrait of whoever the next suggested buff would be cast on." },
        { key = "showSpellIcon",  name = "Spell Icon",  type = "checkbox", sameRow = true,
            tooltip = "Show the icon of the next suggested buff." },

        { type = "revert" },

        { type = "separator" },

        { type = "resetPosition", tooltip = "Return the button to its default position on screen." },
    }

    LLS:RegisterFrame("BuffMeButton", {
        frame = BuffMeContainer,
        displayName = "Buff Me",
        storage = BuffMeDB.editModeLayouts,
        -- Account wide, like Blizzard's own "show in edit mode" checkboxes.
        IsShownInEditMode = function() return not BuffMeDB.editModeHidden end,
        SetShownInEditMode = function(shown) BuffMeDB.editModeHidden = not shown or nil end,
        selectionInsets = { left = 4, right = 4, top = 4, bottom = 4 },

        settings = settings,

        -- No layout owns the button anymore -- every override goes, BuffMeDB's own
        -- settings show through again.
        RestoreOwnSettings = function()
            BuffMe_ClearLookOverrides()
        end,

        GetSetting = function(key) return BuffMe_GetLook(key) end,
        SetSetting = function(key, value) BuffMe_SetLookOverride(key, value) end,
        -- A change from the settings dialog itself (while editing, or on a settings
        -- page outside Edit Mode) -- goes wherever BuffMe_SetLook decides: the owning
        -- layout's override, or BuffMeDB directly.
        EditSetting = function(key, value) BuffMe_SetLook(key, value) end,

        GetPosition = function() return BuffMe_GetPosition() end,
        GetDefaultPosition = function() return BuffMe_GetDefaultPosition() end,
        -- Applying a stored layout's position, or dragging while that layout owns
        -- the button -- session-only, never BuffMeDB.pos.
        SetPosition = function(point, relativePoint, x, y)
            BuffMe_SetPosition(point, relativePoint, x, y)
        end,
        -- Dragging while no layout owns the button -- BuffMeDB.pos.
        EditPosition = function(point, relativePoint, x, y)
            BuffMe_EditPosition(point, relativePoint, x, y)
        end,
    })

    BuffMe_SetupEditMode = nil
end
