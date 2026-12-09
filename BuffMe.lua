local ADDON_NAME = "BuffMe"

function BuffMe_Debug(msg)
    if BuffMeCharDB and BuffMeCharDB.diagnosticMode then
        DEFAULT_CHAT_FRAME:AddMessage("|cff888888[BuffMe]|r " .. tostring(msg))
        local log = BuffMeCharDB.diagnosticLog
        if log then
            table.insert(log, date("%H:%M:%S") .. "  " .. tostring(msg))
            if #log > 500 then
                table.remove(log, 1)
            end
        end
    end
end

-- The combat log (COMBAT_LOG_EVENT_UNFILTERED / CombatLogGetCurrentEventInfo) is closed to
-- addons entirely on this client -- by design, not a beta gap: the modern engine keeps it
-- server-side. Every piece of BuffMe's learning engine that used to key off CLEU (proc
-- detection, self-only redirect detection, group-cast/batch-correlation, aura-source
-- learning, global-singleton relocation, buff-swap typeGroup merging) is re-derived below
-- from UNIT_AURA diffing across every tracked unit instead, anchored to a single pendingCast
-- record created on UNIT_SPELLCAST_SUCCEEDED. See plan.md's "Confirmed BuffMe-specific
-- findings" for the original CLEU-based design this replaces.

-- UnitBuff is gone entirely on this client (not just deprecated -- confirmed in-game:
-- "attempt to call a nil value" at every call site). C_UnitAuras.GetAuraDataByIndex is
-- the replacement; this shim returns the same 9-value legacy shape (name, rank, icon,
-- count, debuffType, duration, expirationTime, unitCaster, isStealable) so every
-- by-index enumeration loop in this addon keeps working unchanged. `rank` has no modern
-- equivalent and is always nil -- the rank display in config.lua's Spell Groups panel
-- will show blank as a result (same degradation already flagged in the port report).
-- CONFIRMED (2026-11-28, in-game error, while in combat): C_UnitAuras.GetAuraDataByIndex
-- itself throws "Auras cannot be accessed when secret while tainted by 'BuffMe'" -- the
-- SAME Secret Value wall RememberMe hit via AuraUtil.ForEachAura, except here it blocks
-- the raw by-index read directly, even for the player's OWN buffs ("player" unit), and
-- specifically while in combat. This is the one call every buff-enumeration loop in this
-- addon goes through, so pcall it defensively -- see the architectural note this fix
-- prompted in the conversation this session for the bigger-picture implication (BuffMe's
-- whole design depends on reading buffs, which may be systematically unreliable in
-- exactly the moment -- combat -- that matters most for a buff-management addon).
-- `spellId` (2026-12-08, totem harvesting) is appended as a 10th return value, past
-- the legacy 9-value tuple every existing caller destructures positionally -- adding a
-- trailing value is backward-compatible (Lua silently drops extra results from a
-- fixed-count multiple assignment), so no existing call site needs to change.
function BuffMe_UnitBuffCompat(unit, index)
    if not (C_UnitAuras and C_UnitAuras.GetAuraDataByIndex) then return nil end
    local ok, aura = pcall(C_UnitAuras.GetAuraDataByIndex, unit, index, "HELPFUL")
    if not ok or not aura then return nil end
    return aura.name, nil, aura.icon, aura.applications, aura.dispelName,
           aura.duration, aura.expirationTime, aura.sourceUnit, aura.isStealable,
           aura.spellId
end

-- GetNumTrackingTypes/GetTrackingInfo are gone on this client (confirmed in-game:
-- "attempt to call a nil value"). C_Minimap.* is the replacement -- confirmed via OPie's
-- own Tracking.lua (OPie\Bundle\Tracking.lua), which runs cleanly here.
-- C_Minimap.GetTrackingInfo(index) returns a table, not positional values -- these shims
-- flatten it back to the old (name, texture, active, type, subType, spellID) tuple so
-- existing call sites (optimizer.lua, spells.lua) don't need restructuring.
function BuffMe_GetNumTrackingTypesCompat()
    if C_Minimap and C_Minimap.GetNumTrackingTypes then
        return C_Minimap.GetNumTrackingTypes()
    end
    if GetNumTrackingTypes then return GetNumTrackingTypes() end
    return 0
end

function BuffMe_GetTrackingInfoCompat(index)
    if C_Minimap and C_Minimap.GetTrackingInfo then
        local ti = C_Minimap.GetTrackingInfo(index)
        if not ti then return nil end
        return ti.name, ti.texture, ti.active, ti.type, ti.subType, ti.spellID
    end
    if GetTrackingInfo then return GetTrackingInfo(index) end
    return nil
end

-- Initialized from InCombatLockdown() (a live query), not hardcoded false -- a /reload
-- or relog that happens WHILE already in combat (confirmed: this is exactly how the
-- Secret Value aura-read crash was first hit) never sees PLAYER_REGEN_DISABLED fire,
-- since that transition already happened before this addon loaded this time. Starting
-- from a live query instead of an assumed-false default means BuffMe goes idle
-- correctly from the very first frame after a combat-time reload, not just after the
-- NEXT real combat transition.
local inCombat        = InCombatLockdown()
local lastCastAttempt = nil  -- { spellId, unit, spellName } — for error-based learning
local rescanPending   = false

-- A unit's name may come back as an opaque Secret Value on this client in some contexts.
-- issecretvalue() itself is only present on clients that have the feature.
local function SafeUnitName(name)
    if name == nil then return nil end
    if issecretvalue and issecretvalue(name) then return nil end
    return name
end

-- CONFIRMED (2026-11-28, in-game error, NOT during combat): UnitExists/UnitIsPlayer/
-- UnitIsFriend/UnitCanAttack/UnitIsDeadOrGhost/UnitInRange can return a Secret Value
-- boolean for a non-party/arbitrary unit token ("target", "mouseover", a CLEU-style
-- caster unit, ...) even when that unit turns out to be an ordinary friendly player --
-- "attempt to perform boolean test on a secret boolean value" when used directly in an
-- `and`/`if` chain. A plain "player"/partyN/raidN literal token is not expected to hit
-- this (every confirmed failure so far involves "target" or a dynamically-resolved
-- unit), but every call against a non-literal-party unit should be routed through this
-- before being tested.
function BuffMe_SafeBool(v)
    if issecretvalue and issecretvalue(v) then return nil end
    return v
end

-- [guid] = true; units BuffMe cannot interact with at all this session ("Can't target
-- trivial" — on Ascension this fired for real, appropriately-leveled players who are
-- isolated by a challenge/instance mechanic like "Adventure Mode", not just low-level
-- targets; unconfirmed whether this specific rejection still exists on this client, but
-- the handling is harmless to keep). Session-only by design: in-memory, never written to
-- SavedVariables, so it clears itself on reload/logout and is also wiped on every roster change.
local trivialTargets = {}

-- true if `unit` was rejected with "Can't target trivial" this session.
-- CONFIRMED (2026-12-09, in-game error, both in and out of combat):
-- "attempted to index a table that cannot be indexed with secret keys" --
-- UnitGUID("target") can return a Secret Value (same wall documented elsewhere in this
-- file for UnitExists/UnitIsPlayer/etc. on non-party-literal tokens), and using one
-- directly as a table key (trivialTargets[guid]) throws immediately, unlike the
-- boolean-test error BuffMe_SafeBool was originally written for -- it's still the
-- right guard (it unconditionally nils out any secret value, not just boolean ones),
-- it just wasn't applied here yet.
function BuffMe_IsTrivialTarget(unit)
    local guid = unit and BuffMe_SafeBool(UnitGUID(unit))
    return guid ~= nil and trivialTargets[guid] or false
end

-- Resolve a unit GUID to a unit token by checking every tracked unit (raid-wide when in a
-- raid, else player + party) plus target.
local function GUIDToUnit(guid)
    if not guid then return nil end
    for _, u in ipairs(BuffMe_GetTrackedUnits()) do
        if UnitGUID(u) == guid then return u end
    end
    -- Same Secret-Value guard as BuffMe_IsTrivialTarget above -- "target" is a
    -- non-party-literal token, so UnitGUID("target") can come back secret.
    if BuffMe_SafeBool(UnitExists("target")) and BuffMe_SafeBool(UnitGUID("target")) == guid then return "target" end
end

-- pendingCast anchors every CLEU-replacement heuristic below to "a cast the player just
-- confirmed" (set on UNIT_SPELLCAST_SUCCEEDED). Unlike the old CLEU-less fallback (which
-- only ever covered spells with no numeric ID), this is now the ONLY registration/learning
-- path, for every spell. targetUnit/startTime drive self-only-redirect and group-cast-window
-- matching below. Deliberately NOT cleared the moment one unit resolves it — a single
-- raid-wide "Greater X" cast needs multiple tracked units' UNIT_AURA events, arriving across
-- real seconds (see GROUP_CAST_WINDOW), to each match against the same pendingCast.
local pendingCast = nil  -- { name, spellId, targetUnit, startTime, instanceId }
local nextCastInstanceId = 0  -- see AccumulateGroupCast below for why this exists

local playerBuffCache = {}   -- [buffName] = true; tracks current player buffs for diff

-- GROUP_CAST_WINDOW: confirmed (pre-port, via CLEU in a real 16-person raid) that a single
-- raid-wide splash cast's per-recipient confirmations can spread across ~1-2 real seconds,
-- not one frame. The same is true of UNIT_AURA for the same reason (server ticks, not
-- client framerate) — kept as the shared window for both pendingCast matching and
-- group-cast GUID accumulation below.
local GROUP_CAST_WINDOW = 3
local pendingGroupCastGUIDs = {}  -- [accumKey] = { [guid] = true, ... }
local pendingGroupCastStart = {}  -- [accumKey] = GetTime() when its gcSet was first created

-- recentlyLost: [unit] = { name = auraName, time = GetTime() } — last buff name lost by each
-- tracked unit, within GROUP_CAST_WINDOW. Replaces CLEU's pendingRemovals cross-matching for
-- global-singleton detection (e.g. "Bless" — recasting on a new target strips it from whoever
-- had it before; the same aura name lost on unit A and gained on unit B shortly after means
-- the server only allows one live instance of it anywhere).
local recentlyLost = {}

-- CONFIRMED BUG (2026-12-03, user report: Blessing of Wisdom got permanently stuck
-- groupCast=true, causing it to always win over Kings/Might and always force-cast on
-- "player" regardless of which unit's slot was actually empty -- see SelectSpellForGroup
-- in optimizer.lua, which always prefers a groupCast sibling). Root cause: this used to
-- key pendingGroupCastGUIDs purely by spellName across a rolling 3-second window, with no
-- way to tell one real multi-target splash cast apart from two ordinary SEPARATE
-- single-target casts of the same spell to different units within 3 seconds of each
-- other -- exactly what happens buffing yourself, then immediately buffing a party
-- member. Both looked identical: "spell X landed on 2+ distinct GUIDs within the
-- window, one of them being the player." Fix: key the accumulator by (spellName,
-- instanceId) instead, where instanceId identifies ONE actual cast attempt (set on
-- pendingCast when UNIT_SPELLCAST_SUCCEEDED fires, see nextCastInstanceId above) -- so
-- two separate casts, even of the same spell seconds apart, never share a bucket, while
-- a genuine single raid-wide cast (one pendingCast, several UNIT_AURA confirmations as
-- it lands on each recipient) still correctly accumulates under the same key.
local function AccumulateGroupCast(spellId, spellName, destGUID, playerGUID, instanceId)
    if not (spellId and spellName and destGUID and instanceId) then return end
    if BuffMe_SafeBool(UnitExists("pet")) and destGUID == UnitGUID("pet") then return end
    local accumKey = spellName .. "#" .. tostring(instanceId)
    local gcSet = pendingGroupCastGUIDs[accumKey]
    if not gcSet then
        gcSet = {}
        pendingGroupCastGUIDs[accumKey] = gcSet
        pendingGroupCastStart[accumKey] = GetTime()
    end
    gcSet[destGUID] = true
    if gcSet[playerGUID] then
        local distinctCount = 0
        for _ in pairs(gcSet) do distinctCount = distinctCount + 1 end
        if distinctCount >= 2 then
            local gcEntry = BuffMeCharDB.spells[spellId]
            if gcEntry and not gcEntry.groupCast then
                BuffMe_MarkGroupCast(spellId)
                BuffMe_Debug("Group-cast confirmed: \"" .. spellName ..
                    "\" applied to " .. distinctCount ..
                    " units from one self-cast")
            end
        end
    end
end

-- Build a fresh snapshot of the player's current buffs without emitting diff messages.
-- Called on login/reload so the first real UNIT_AURA doesn't report every existing buff.
local function SnapshotPlayerBuffs()
    playerBuffCache = {}
    local i = 1
    while true do
        local name = BuffMe_UnitBuffCompat("player", i)
        if not name then break end
        playerBuffCache[name] = true
        i = i + 1
    end
end

-- Diff current player buffs against the cache; log changes, update cache.
-- Returns gained (list), lost (list) — always populated regardless of diagnostic mode,
-- so callers can use them for typeGroup learning even when diagnostics are off.
local function DiffPlayerBuffs()
    local current = {}
    local gained  = {}
    local lost    = {}
    local i = 1
    while true do
        local name = BuffMe_UnitBuffCompat("player", i)
        if not name then break end
        current[name] = true
        i = i + 1
    end
    for name in pairs(current) do
        if not playerBuffCache[name] then
            table.insert(gained, name)
            BuffMe_Debug("Buff gained: \"" .. name .. "\"")
        end
    end
    for name in pairs(playerBuffCache) do
        if not current[name] then
            table.insert(lost, name)
            BuffMe_Debug("Buff lost: \"" .. name .. "\"")
        end
    end
    playerBuffCache = current
    return gained, lost
end

-- Who cast a given buff. UnitBuff is gone on this client (see BuffMe_UnitBuffCompat
-- above), so this is just its sourceUnit field via the same compat shim -- no separate
-- fallback path left to maintain.
local function GetAuraCaster(unit, index)
    local _, _, _, _, _, _, _, caster = BuffMe_UnitBuffCompat(unit, index)
    return caster
end

-- ── Passive raid-wide "displaces" detection (Candidate Merges) + group-cast/singleton/
--    aura-source learning for every tracked unit ─────────────────────────────────────────
-- Independent of DiffPlayerBuffs above (which drives trusted, auto-merged learning for the
-- player's own confirmed casts). This tracks every raid/party member's buff *names* (cheap,
-- no tooltip reads unless something actually changed) so the same UNIT_AURA event can also
-- confirm group-cast spread, learn who casts an unregistered buff, and detect global-singleton
-- relocation — all signals CLEU used to provide via its destGUID/sourceGUID broadcast.
local unitBuffCache    = {}  -- [unit] = { [buffName] = true }
local unitBuffSigCache = {}  -- [unit] = { [normalName] = sig }

-- Locate a named buff's current index on a unit, or nil if not present.
local function FindBuffIndex(unit, buffName)
    local i = 1
    while true do
        local name = BuffMe_UnitBuffCompat(unit, i)
        if not name then return nil end
        if name == buffName then return i end
        i = i + 1
    end
end

-- Snapshot only units not already cached (new joiners), so an existing member's cache
-- (and its accumulated sig cache) survives an unrelated roster change.
local function SnapshotNewTrackedUnits()
    for _, u in ipairs(BuffMe_GetTrackedUnits()) do
        if UnitExists(u) and not unitBuffCache[u] then
            local cache = {}
            local i = 1
            while true do
                local name = BuffMe_UnitBuffCompat(u, i)
                if not name then break end
                cache[name] = true
                i = i + 1
            end
            unitBuffCache[u] = cache
        end
    end
end

-- Force a full re-baseline of EVERY currently tracked unit's cache (unlike
-- SnapshotNewTrackedUnits, which only fills in units missing from the cache). Called on
-- leaving combat: every unit's cache was frozen at its pre-combat state for the whole
-- fight (UNIT_AURA is fully skipped in combat -- see its handler), so diffing against
-- that stale snapshot post-combat would report everything that changed mid-fight as one
-- big simultaneous "gained"/"lost" batch -- plausible to misfire learning heuristics
-- that assume a single buff changing at a time (e.g. the 1-for-1 swap/typeGroup-merge
-- check). A silent resync avoids ever diffing across the combat gap at all.
local function ResyncTrackedUnitBuffs()
    for _, u in ipairs(BuffMe_GetTrackedUnits()) do
        if UnitExists(u) then
            local cache = {}
            local i = 1
            while true do
                local name = BuffMe_UnitBuffCompat(u, i)
                if not name then break end
                cache[name] = true
                i = i + 1
            end
            unitBuffCache[u] = cache
        end
    end
end

-- Diff one unit's buffs against its cache; returns gained/lost name lists. Also opportunistically
-- caches a tooltip sig for each newly-gained buff (cheap: bounded to the delta, not the whole list).
local function DiffUnitBuffs(unit)
    local cache = unitBuffCache[unit] or {}
    local current, gained, lost = {}, {}, {}
    local i = 1
    while true do
        local name = BuffMe_UnitBuffCompat(unit, i)
        if not name then break end
        current[name] = true
        if not cache[name] then table.insert(gained, name) end
        i = i + 1
    end
    for name in pairs(cache) do
        if not current[name] then table.insert(lost, name) end
    end
    unitBuffCache[unit] = current

    for _, name in ipairs(gained) do
        local normalName = BuffMe_NormalizeName(name)
        unitBuffSigCache[unit] = unitBuffSigCache[unit] or {}
        if not unitBuffSigCache[unit][normalName] then
            local idx = FindBuffIndex(unit, name)
            if idx then
                local sig = BuffMe_GetUnitBuffInfo(unit, idx)
                if sig and sig ~= "" then
                    unitBuffSigCache[unit][normalName] = sig
                end
            end
        end
    end

    return gained, lost
end

-- Non-combat only (the point of this feature is catching end-of-raid buffing, not adding
-- per-event cost mid-fight). A clean 1-for-1 swap whose old and new tooltip sigs match is
-- strong evidence the two buffs displace each other; queued for user review rather than
-- auto-merged (see BuffMe_RecordCandidatePair). Takes pre-computed gained/lost so the caller
-- (the UNIT_AURA handler) only diffs each unit once per event.
local function CheckDisplacedBuffPair(unit, gained, lost)
    if inCombat or not BuffMe_LearnModeEnabled() then return end
    if #gained == 1 and #lost == 1 and gained[1] ~= lost[1] then
        local gName, lName = gained[1], lost[1]
        local gSig = unitBuffSigCache[unit] and unitBuffSigCache[unit][BuffMe_NormalizeName(gName)]
        local lSig = unitBuffSigCache[unit] and unitBuffSigCache[unit][BuffMe_NormalizeName(lName)]
        if gSig and lSig and BuffMe_SigsMatch(gSig, lSig) then
            BuffMe_RecordCandidatePair(lName, gName, unit)
        end
    end
end

-- Resolve a spell name to its numeric ID via the spellbook, as a fallback when
-- UNIT_SPELLCAST_SUCCEEDED doesn't carry one (varies by server/emulator). Tries the modern
-- C_SpellBook namespace first; falls back to the legacy GetNumSpellTabs/GetSpellBookItemInfo
-- globals (unconfirmed whether either still works on this client — neither was explicitly
-- listed as removed, but GetSpellBookItemName was, suggesting partial migration). If neither
-- API resolves an ID, the caller falls back to a synthetic "__SpellName" key, same as before.
local function FindSpellIdInBook(spellName)
    if C_SpellBook and C_SpellBook.GetNumSpellBookSkillLines and C_SpellBook.GetSpellBookSkillLineInfo
    and C_SpellBook.GetSpellBookItemInfo then
        local bank = (Enum and Enum.SpellBookSpellBank and Enum.SpellBookSpellBank.Player) or 0
        for tab = 1, C_SpellBook.GetNumSpellBookSkillLines() do
            local lineInfo = C_SpellBook.GetSpellBookSkillLineInfo(tab)
            if lineInfo and lineInfo.itemIndexOffset and lineInfo.numSpellBookItems then
                for i = lineInfo.itemIndexOffset + 1, lineInfo.itemIndexOffset + lineInfo.numSpellBookItems do
                    local itemInfo = C_SpellBook.GetSpellBookItemInfo(i, bank)
                    if itemInfo and itemInfo.spellID then
                        local name = BuffMe_GetSpellInfoCompat(itemInfo.spellID)
                        if name == spellName then return itemInfo.spellID end
                    end
                end
            end
        end
        return nil
    end
    if type(GetNumSpellTabs) == "function" and type(GetSpellTabInfo) == "function"
    and type(GetSpellBookItemInfo) == "function" then
        for tab = 1, GetNumSpellTabs() do
            local _, _, offset, numSpells = GetSpellTabInfo(tab)
            for i = offset + 1, offset + numSpells do
                local spellType, spellId = GetSpellBookItemInfo(i, BOOKTYPE_SPELL)
                if spellType == "SPELL" and spellId then
                    local name = BuffMe_GetSpellInfoCompat(spellId)
                    if name == spellName then return spellId end
                end
            end
        end
        return nil
    end
    BuffMe_Debug("FindSpellIdInBook: no spellbook enumeration API available on this client " ..
        "(tried C_SpellBook and legacy globals) — \"" .. spellName .. "\" will use a synthetic key")
    return nil
end

local frame = CreateFrame("Frame", "BuffMeFrame")
frame:RegisterEvent("ADDON_LOADED")
frame:RegisterEvent("GROUP_ROSTER_UPDATE")
frame:RegisterEvent("UNIT_AURA")
frame:RegisterEvent("PLAYER_REGEN_DISABLED")
frame:RegisterEvent("PLAYER_REGEN_ENABLED")
frame:RegisterEvent("PLAYER_ENTERING_WORLD")
frame:RegisterEvent("SPELLS_CHANGED")
frame:RegisterEvent("UI_ERROR_MESSAGE")
frame:RegisterEvent("UNIT_SPELLCAST_SUCCEEDED")
frame:RegisterEvent("UNIT_SPELLCAST_SENT")
frame:RegisterEvent("PLAYER_TARGET_CHANGED")
frame:RegisterEvent("PLAYER_TALENT_UPDATE")

local function RefreshUI()
    if BuffMe_UpdateContainerLayout then BuffMe_UpdateContainerLayout() end
    if BuffMe_UpdateBadge           then BuffMe_UpdateBadge()           end
    if BuffMe_UpdatePreviewIcons    then BuffMe_UpdatePreviewIcons()    end
    if BuffMe_RefreshPanel          then BuffMe_RefreshPanel()          end
end

-- Throttle: rescans accumulate and fire at most once per REFRESH_THROTTLE seconds via
-- OnUpdate, instead of once per frame. RefreshUI does a full party aura scan plus the
-- optimizer pass (BuffMe_GetNextCast) — cheap for one call, but UNIT_AURA/roster/target
-- events can arrive in bursts (nameplates, procs, other party members' auras ticking) in
-- a dungeon, and re-running the full pass every single frame during such a burst is the
-- source of visible stutter. A few seconds of staleness on the badge/preview icons is a
-- non-issue since the button itself always resolves the live state on click.
local REFRESH_THROTTLE = 2
local lastRefreshTime = 0
frame:SetScript("OnUpdate", function(self, elapsed)
    -- Expire group-cast accumulation batches and the pendingCast window — not unconditionally
    -- every frame (a raid-wide splash cast's confirmations can spread across several seconds).
    local now = GetTime()
    if next(pendingGroupCastGUIDs) then
        for spellName, startTime in pairs(pendingGroupCastStart) do
            if now - startTime > GROUP_CAST_WINDOW then
                pendingGroupCastGUIDs[spellName] = nil
                pendingGroupCastStart[spellName]  = nil
            end
        end
    end
    if pendingCast and now - (pendingCast.startTime or 0) > GROUP_CAST_WINDOW then
        pendingCast = nil
    end
    for unit, info in pairs(recentlyLost) do
        if now - info.time > GROUP_CAST_WINDOW then
            recentlyLost[unit] = nil
        end
    end

    if not inCombat then
        if now - lastRefreshTime >= REFRESH_THROTTLE then
            lastRefreshTime = now
            -- Drain a batch of the effect-group discovery queue (tooltip reads — the
            -- expensive step) every tick. A match means new coverage data landed, so
            -- force a refresh even if nothing else requested one this tick.
            if BuffMe_ProcessScanQueue and BuffMe_ProcessScanQueue() then
                rescanPending = true
            end
            if rescanPending then
                rescanPending = false
                RefreshUI()
            end
        end
    end
end)

local function ScheduleRescan()
    rescanPending = true
end

function BuffMe_ForceRefresh()
    -- Entirely idle during combat by design, same as every piece RefreshUI calls
    -- (BuffMe_UpdateBadge/UpdatePreviewIcons/RefreshPanel all already no-op in combat
    -- on their own -- see their own comments in ui.lua) -- but checked HERE too,
    -- one single early return, rather than relying on each of those to skip their
    -- own work. Matters now that PLAYER_TARGET_CHANGED calls this directly instead
    -- of going through the throttled OnUpdate path (which already skipped all of
    -- this in combat): rapid retargeting mid-fight would otherwise still pay for 4
    -- function calls + a GetTime() every single switch, for work that was always
    -- going to immediately bail out anyway.
    if inCombat then return end
    lastRefreshTime = GetTime()
    RefreshUI()
end

-- Detect "more powerful spell" error strings (localization may vary on private servers)
local ERROR_PATTERNS = {
    "more powerful",
    "already active",
    "cannot be cast",
}

-- Detect hostile-target-required errors.  These spells incidentally apply a buff to
-- the caster but cannot be used on party members — mark them ineligible permanently.
local HARM_TARGET_PATTERNS = {
    "hostile",
    "must be an enemy",
    "can only be used on enemies",
    "only use that on enemies",
    "requires a harmful",
    "requires an enemy",
}

-- Detect "can't target trivial" rejections — a per-target, not per-spell, restriction.
local TRIVIAL_TARGET_PATTERNS = {
    "target trivial",
}

-- Detect "invalid target" rejections. Clear the in-flight cast attempt to stop the
-- retry cascade; do not permanently modify the spell DB (the error is too ambiguous).
local INVALID_TARGET_PATTERNS = {
    "invalid target",
    "you have selected an invalid target",
}

local function IsBouncedError(msg)
    if type(msg) ~= "string" then return false end
    local lower = msg:lower()
    for _, pat in ipairs(ERROR_PATTERNS) do
        if lower:find(pat, 1, true) then return true end
    end
    return false
end

local function IsHarmTargetError(msg)
    if type(msg) ~= "string" then return false end
    local lower = msg:lower()
    for _, pat in ipairs(HARM_TARGET_PATTERNS) do
        if lower:find(pat, 1, true) then return true end
    end
    return false
end

local function IsTrivialTargetError(msg)
    if type(msg) ~= "string" then return false end
    local lower = msg:lower()
    for _, pat in ipairs(TRIVIAL_TARGET_PATTERNS) do
        if lower:find(pat, 1, true) then return true end
    end
    return false
end

local function IsInvalidTargetError(msg)
    if type(msg) ~= "string" then return false end
    local lower = msg:lower()
    for _, pat in ipairs(INVALID_TARGET_PATTERNS) do
        if lower:find(pat, 1, true) then return true end
    end
    return false
end

-- Handler for "more powerful spell" rejections, called from UI_ERROR_MESSAGE.
-- (Previously also called from CLEU SPELL_CAST_FAILED as a redundant path for servers that
-- didn't fire UI_ERROR_MESSAGE; that path is gone along with CLEU. If this ever turns out to
-- miss rejections on this client, that's the thing to revisit.)
-- Reads and clears lastCastAttempt; safe to call when lastCastAttempt is nil.
local function HandleBouncedCast()
    if not lastCastAttempt then return end
    local targetUnit   = lastCastAttempt.unit
    local ourSpellName = lastCastAttempt.spellName
    local ourKey       = lastCastAttempt.spellId
    BuffMe_Debug("Cast rejected: \"" .. (ourSpellName or "?") .. "\"")
    if targetUnit and ourSpellName and BuffMe_SafeBool(UnitExists(targetUnit)) then
        local blockingBuff = BuffMe_FindBlockingBuff(targetUnit, ourSpellName)
        if blockingBuff then
            BuffMe_Debug("Blocking aura found: \"" .. blockingBuff .. "\"")
            local blockerNorm = BuffMe_NormalizeName(blockingBuff)
            local ourNorm     = BuffMe_NormalizeName(ourSpellName)
            local blockerTG   = BuffMeCharDB.auraToTypeGroup[blockerNorm]
            local ourTG       = BuffMeCharDB.auraToTypeGroup[ourNorm]
            if not blockerTG and ourTG then
                -- Blocker is not in our DB (external/unknown buff) — register it directly.
                -- New-relationship discovery, gated by Learn Mode.
                if BuffMe_LearnModeEnabled() then
                    BuffMe_RegisterAuraInTypeGroup(blockingBuff, ourTG)
                    BuffMe_Debug("Registered external blocker \"" .. blockingBuff .. "\" in typeGroup \"" .. ourTG .. "\"")
                else
                    BuffMe_Debug("Learn mode off: skipping registration of external blocker \"" .. blockingBuff .. "\"")
                end
            else
                -- Both sides known — merge (or same TG already, merge is a no-op)
                BuffMe_MergeTypeGroups(ourSpellName, blockingBuff)
                for sid, entry in pairs(BuffMeCharDB.spells) do
                    if entry.auraName == blockingBuff then
                        BuffMe_Debug("Linking targetGroup: " .. tostring(ourKey) .. " + " .. tostring(sid))
                        BuffMe_LinkTargetGroup(ourKey, sid)
                        break
                    end
                end
            end
            -- Populate effect groups for both our spell and the blocker so the Effect Groups
            -- panel can display them and the optimizer can match them in future passes.
            local ourEntry = ourKey and BuffMeCharDB.spells[ourKey]
            local ourSig, ourValue = ourEntry and BuffMe_GetOurSpellInfo(ourEntry)
            if ourSig and ourSig ~= "" and (ourTG or BuffMeCharDB.auraToTypeGroup[ourNorm]) then
                local resolvedTG = ourTG or BuffMeCharDB.auraToTypeGroup[ourNorm]
                BuffMe_RegisterInEffectGroup(ourSig, resolvedTG, ourNorm, ourSpellName, ourValue)
                -- Scan the blocker's tooltip; if it matches our sig, register it too
                if BuffMe_SafeBool(UnitExists(targetUnit)) then
                    local bi = 1
                    while true do
                        local bn = BuffMe_UnitBuffCompat(targetUnit, bi)
                        if not bn then break end
                        if bn == blockingBuff then
                            local bSig, bValue = BuffMe_GetUnitBuffInfo(targetUnit, bi)
                            if bSig == ourSig then
                                BuffMe_RegisterInEffectGroup(ourSig, resolvedTG, blockerNorm, blockingBuff, bValue)
                                BuffMe_Debug("Effect group entry: \"" .. blockingBuff .. "\" value=" .. (bValue or 0))
                            end
                            break
                        end
                        bi = bi + 1
                    end
                end
            end
        else
            -- Dump every buff on the target so the user can identify the blocker manually.
            BuffMe_Debug("No blocking aura auto-identified on " .. targetUnit ..
                " for \"" .. ourSpellName .. "\" — dumping target buffs:")
            local bi = 1
            while true do
                local bn = BuffMe_UnitBuffCompat(targetUnit, bi)
                if not bn then break end
                local caster = GetAuraCaster(targetUnit, bi)
                BuffMe_Debug("  [" .. bi .. "] \"" .. bn .. "\" (caster: " .. (caster or "?") .. ")")
                bi = bi + 1
            end
        end
    end
    lastCastAttempt = nil
end

-- Resolves pendingCast against a newly-gained aura on `unit`. Called at most once per
-- gained buff per UNIT_AURA event; may be called once per tracked unit for the same
-- pendingCast as a single group-wide cast confirms across several units in turn — each
-- call both (re-)registers the spell (idempotent) and feeds group-cast GUID accumulation,
-- matching the original per-destGUID CLEU semantics.
local function ResolvePendingCastOnUnit(unit, auraName)
    local pending = pendingCast
    if not pending then return end

    local sid = pending.spellId or FindSpellIdInBook(pending.name)
    if not sid then
        sid = "__" .. pending.name
    end

    local isNew = not BuffMeCharDB.spells[sid]
    BuffMe_RegisterSpell(sid, pending.name, auraName)

    local entry = BuffMeCharDB.spells[sid]
    if entry then BuffMe_CaptureAuraTooltip(unit, entry) end

    local normalAura = BuffMe_NormalizeName(auraName)
    local tg = BuffMeCharDB.auraToTypeGroup[normalAura]
    local unitName = SafeUnitName(UnitName(unit))
    if tg and unitName then
        BuffMe_RecordLastCast(tg, unitName, sid)
    end

    -- Secret-Value guard (2026-12-09, see BuffMe_IsTrivialTarget's comment above) --
    -- `unit` here can be "target", so UnitGUID(unit) can come back secret; destGUID
    -- ends up as a table key inside AccumulateGroupCast, which would throw the same
    -- "cannot be indexed with secret keys" error BuffMe_IsTrivialTarget hit.
    local destGUID = BuffMe_SafeBool(UnitGUID(unit))
    if destGUID then
        AccumulateGroupCast(sid, pending.name, destGUID, UnitGUID("player"), pending.instanceId)
    end

    if isNew then
        local idStr = type(sid) == "number" and ("ID " .. sid) or ("key \"" .. sid .. "\"")
        if auraName ~= pending.name then
            BuffMe_Debug("Registered: spell \"" .. pending.name .. "\" → aura \"" ..
                auraName .. "\" (" .. idStr .. ") on " .. unit)
        else
            BuffMe_Debug("Registered: \"" .. pending.name .. "\" (" .. idStr .. ") on " .. unit)
        end
    end

    lastCastAttempt = nil
    BuffMe_ForceRefresh()
end

-- "target" is not a stable tracked unit (no persistent buff-name cache is kept for it — the
-- token can point at a different player on every retarget), so pendingCast resolution for an
-- open-world friendly target is a direct existence check rather than a diff: good enough to
-- clear the pending state and refresh, but preference recording is skipped, matching the
-- original CLEU-era behavior's stated limitation for non-party targets.
local function ResolveTargetPendingCast()
    if not pendingCast or pendingCast.targetUnit ~= "target" then return end
    if not BuffMe_SafeBool(UnitExists("target")) then return end
    local i = 1
    while true do
        local name = BuffMe_UnitBuffCompat("target", i)
        if not name then break end
        if name == pendingCast.name then
            BuffMe_Debug("Resolved pendingCast on open-world target: \"" .. pendingCast.name .. "\"")
            lastCastAttempt = nil
            BuffMe_ForceRefresh()
            return
        end
        i = i + 1
    end
end

frame:SetScript("OnEvent", function(self, event, ...)
    if event == "ADDON_LOADED" then
        local name = ...
        if name == ADDON_NAME then
            BuffMe_InitDB()
            if BuffMe_UpdateLockIcon then BuffMe_UpdateLockIcon() end
            if BuffMe_ApplyScale     then BuffMe_ApplyScale(BuffMeDB.uiScale or 1.0) end
            -- Edit Mode (EditMode.lua): register with LibLayoutSettings-1.0 first --
            -- if a HUD layout already owns the button, this applies its stored
            -- position/look immediately (via BuffMe_SetPosition/BuffMe_SetLookOverride).
            -- Refreshing size/font afterward is correct either way, since
            -- BuffMe_GetLook already reflects whatever RegisterFrame just applied.
            -- BuffMeDB.pos only gets applied here when nothing claimed the button --
            -- otherwise it would stomp the layout's own position right after setup.
            if BuffMe_SetupEditMode    then BuffMe_SetupEditMode() end
            if BuffMe_RefreshButtonSize then BuffMe_RefreshButtonSize() end
            if BuffMe_RefreshFontSize   then BuffMe_RefreshFontSize() end
            if BuffMeDB.pos and not (BuffMe_EditMode_Owns and BuffMe_EditMode_Owns()) and BuffMe_SetPosition then
                BuffMe_SetPosition(BuffMeDB.pos.point, BuffMeDB.pos.relativePoint, BuffMeDB.pos.x, BuffMeDB.pos.y)
            end
            -- ui.lua keeps its own separate `inCombat` local (defaults false) only ever
            -- updated via this call -- sync it to the real live state right away so a
            -- combat-time reload shows "In Combat" immediately instead of waiting for
            -- the next actual PLAYER_REGEN_DISABLED/ENABLED transition.
            if BuffMe_SetCombatState then BuffMe_SetCombatState(inCombat) end
            DEFAULT_CHAT_FRAME:AddMessage(
                "|cff00ccff[Buff Me]|r loaded. " ..
                "The spell database grows as you buff your party."
            )
        end

    elseif event == "PLAYER_ENTERING_WORLD" then
        -- Skip all buff reading entirely if this fires while already in combat (a
        -- combat-time /reload is exactly how the Secret Value aura-read crash was
        -- first hit) -- PLAYER_REGEN_ENABLED's own catch-up resync (below) covers this
        -- once combat actually ends; there is nothing safe or useful to read right now.
        if not inCombat then
            SnapshotPlayerBuffs()
            SnapshotNewTrackedUnits()
            BuffMe_ScanPartyForEffectGroups(nil)
        end
        ScheduleRescan()

    elseif event == "GROUP_ROSTER_UPDATE" then
        BuffMe_Debug("Roster changed (" .. #BuffMe_GetTrackedUnits() .. " tracked unit(s))")
        -- Roster changed — drop the session-only trivial-target set rather than risk
        -- staleness (a departed member's GUID is harmless to keep, but simplest to reset).
        trivialTargets = {}
        -- Defer ALL buff reading (including a new joiner's initial snapshot) to the
        -- PLAYER_REGEN_ENABLED catch-up resync while in combat -- per explicit design
        -- decision, BuffMe does no buff-related work at all during combat.
        if not inCombat then
            SnapshotNewTrackedUnits()
            BuffMe_ScanPartyForEffectGroups(nil)
        end
        ScheduleRescan()

    elseif event == "UNIT_AURA" then
        -- Entirely idle during combat, by design: this client blocks addon aura reads
        -- as Secret Values specifically while in combat (confirmed in-game, 2026-11-28),
        -- and per explicit user decision BuffMe treats buff suggestions as out of scope
        -- for combat anyway -- not worth fighting a lockdown this tight for a feature
        -- that was never meant to be relied on mid-fight. PLAYER_REGEN_ENABLED's full
        -- resync (below) re-baselines everything the moment combat actually ends.
        if inCombat then return end

        local unit = ...
        if unit == "target" then
            ResolveTargetPendingCast()
            -- CONFIRMED BUG (2026-12-06, user repro: Ester's Blessing of Wisdom was
            -- removed while targeted; no recast was ever suggested). ResolveTargetPendingCast
            -- only acts when a pendingCast is actively awaiting confirmation on this exact
            -- unit -- any OTHER change to the target's own auras (an external buff fading,
            -- a manual removal, anything not caused by our own just-sent cast) fell on the
            -- floor here with no rescan ever scheduled. The suggestion button could stay
            -- stale on the current target indefinitely. ScheduleRescan() is cheap (just
            -- sets a flag the throttled OnUpdate already drains every 2s) -- always call
            -- it so a real coverage change on the target is picked up regardless of cause.
            ScheduleRescan()
            return
        end
        -- UNIT_AURA is registered without RegisterUnitEvent (which only accepts up to two
        -- unit tokens — not enough for a full party/raid), so it fires for every unit token
        -- the client is tracking auras for — nameplates, nearby mobs, other players' pets,
        -- etc. Only player/party/raid auras can affect buff coverage or learning.
        if unit ~= "player" and not unit:match("^party%d$") and not unit:match("^raid%d%d?$") then
            return
        end

        local gained, lost
        if unit == "player" then
            gained, lost = DiffPlayerBuffs()
        else
            gained, lost = DiffUnitBuffs(unit)
        end

        -- Passive raid-wide "displaces" detection — independent of everything below, runs
        -- for every tracked unit including player.
        if unit ~= "player" then
            CheckDisplacedBuffPair(unit, gained, lost)
        end

        -- Aura-source learning (who grants a buff we didn't cast) + pendingCast resolution,
        -- per newly-gained buff.
        for _, auraName in ipairs(gained) do
            local idx = FindBuffIndex(unit, auraName)
            if idx then
                local caster = GetAuraCaster(unit, idx)
                if caster and caster ~= "player" and BuffMe_SafeBool(UnitExists(caster)) and BuffMe_SafeBool(UnitIsPlayer(caster)) then
                    BuffMe_LearnAuraSource(auraName, caster)
                end
            end

            if pendingCast and (auraName == pendingCast.name or unit == pendingCast.targetUnit) then
                ResolvePendingCastOnUnit(unit, auraName)
            end
        end

        -- Self-only redirect: pendingCast was aimed at someone else, but the buff landed on
        -- (or stayed on) "player" instead/as well — e.g. a toggle like "Boon of the Bear".
        --
        -- CONFIRMED BUG (2026-12-03, user report: Blessing of Kings/Might kept getting
        -- permanently re-stuck selfOnly=true even AFTER paladinBlessingSelfOnlyRepairV1
        -- one-time-cleared it — the data repair kept getting silently undone). Root
        -- cause: the `#gained == 1` fallback below fires on ANY single buff gained on
        -- "player" while some unrelated cast is still pending on someone else — not just
        -- a same-cast side effect. Casting Kings on a party member, then picking up any
        -- other single buff on yourself shortly after (a proc, food, a mount, anything)
        -- within the pendingCast window was enough to misreport Kings as landing on the
        -- caster, permanently flagging it selfOnly. Tightened: the fallback now only
        -- fires for an aura BuffMe has never seen before (not in nameToKey) — i.e. a
        -- genuinely unidentified toggle effect, the actual case this was meant to catch
        -- — not a coincidental gain of some OTHER already-known, already-distinct buff.
        -- CURATED GUARD (2026-12-06, user report: Blessing of Kings stuck
        -- selfOnly=true AGAIN, never offered for any non-player target). This exact
        -- heuristic is the one that caused the original 2026-12-02/03 false positives
        -- documented above -- it's fragile by nature (any single buff gained on
        -- "player" sharing a name with an outstanding pendingCast on someone else can
        -- misfire it, confirmed to happen again this session during rapid multi-target
        -- blessing testing). A curated spell's `selfOnly` is authoritative from the
        -- official database -- there's nothing for live inference to correct here,
        -- only something for it to break, same reasoning as every other
        -- BuffMe_IsCurated guard added this session.
        if unit == "player" and pendingCast and pendingCast.targetUnit
        and pendingCast.targetUnit ~= "player"
        and not BuffMe_IsCurated(BuffMe_NormalizeName(pendingCast.name)) then
            for _, auraName in ipairs(gained) do
                local isUnknownAura = not (BuffMeCharDB.nameToKey and BuffMeCharDB.nameToKey[auraName])
                if auraName == pendingCast.name or (#gained == 1 and isUnknownAura) then
                    local sid = pendingCast.spellId
                        or (BuffMeCharDB.nameToKey and BuffMeCharDB.nameToKey[pendingCast.name])
                    if sid and BuffMe_MarkSelfOnly(sid) then
                        BuffMe_Debug("Self-only detected: \"" .. pendingCast.name ..
                            "\" landed on caster despite targeting " .. pendingCast.targetUnit)
                    end
                    break
                end
            end
        end

        -- TypeGroup learning for 1-for-1 buff swaps (e.g. one stance replacing another) —
        -- generalized to any tracked unit, not just the player. Require keyword overlap:
        -- exclusive stances that replace each other but provide different effects share no
        -- keywords and must not be merged.
        --
        -- CURATED GUARD (2026-12-05, static-curation initiative): this exact heuristic
        -- is what merged "Flash of Light" (a heal) into the Paladin "auras" typeGroup
        -- this session -- a false positive from an unrelated heal landing in the same
        -- timing window as an aura swap. Either side of a swap being a curated spell
        -- (BuffMe_IsCurated, spells.lua) now skips the merge entirely: a curated
        -- spell's typeGroup is fixed by the official database, so there is nothing
        -- here for live inference to correct or improve, only something for it to
        -- break.
        if #gained == 1 and #lost == 1 and gained[1] ~= lost[1] and BuffMe_KeywordOverlap(lost[1], gained[1])
        and not BuffMe_IsCurated(BuffMe_NormalizeName(lost[1])) and not BuffMe_IsCurated(BuffMe_NormalizeName(gained[1])) then
            BuffMe_Debug("Buff swap (diff) on " .. unit .. ": \"" .. lost[1] .. "\" → \"" ..
                gained[1] .. "\" — merging typeGroups")
            BuffMe_MergeTypeGroups(lost[1], gained[1])
        end

        -- Global-singleton relocation: a gained name here was lost on a DIFFERENT unit
        -- within the window — the server only allows one live instance of it anywhere.
        --
        -- CONFIRMED BUG (2026-12-05, user correction + GetNextCast's own coverage fix
        -- earlier this session): this heuristic wrongly learned "blessings" (and almost
        -- certainly "auras") as a global singleton. The real event was almost certainly
        -- coincidence, not a relocation — a paladin's own Blessing of Might faded on one
        -- unit (expiry/overwrite) at roughly the same moment a DIFFERENT paladin's
        -- Blessing of Kings/aura landed on someone else; same typeGroup, same-ish
        -- timing, unrelated casters. Any typeGroup that at least one of OUR OWN known
        -- spells belongs to can, by definition, never be a true one-instance-anywhere
        -- effect — we can independently cast our own copy onto any target regardless of
        -- what's already out there, so an apparent "move" is always just two
        -- independent instances of a same-name buff, never a real relocation. Guard
        -- here so this can't be mis-learned again; see
        -- globalTypeGroupsRepairV1 (spells.lua) for clearing anything already stuck.
        local function IsOwnCastableTypeGroup(typeGroup)
            for _, entry in pairs(BuffMeCharDB.spells) do
                local normalAura = BuffMe_NormalizeName(entry.auraName)
                if (BuffMeCharDB.auraToTypeGroup[normalAura] or normalAura) == typeGroup then
                    return true
                end
            end
            return false
        end
        for _, auraName in ipairs(gained) do
            for otherUnit, info in pairs(recentlyLost) do
                if otherUnit ~= unit and info.name == auraName then
                    recentlyLost[otherUnit] = nil
                    local normalAura = BuffMe_NormalizeName(auraName)
                    local tg = BuffMeCharDB.auraToTypeGroup[normalAura] or normalAura
                    -- CURATED GUARD (2026-12-05): IsOwnCastableTypeGroup only catches
                    -- a typeGroup we've already LEARNED a sibling spell for -- a
                    -- curated typeGroup we haven't personally cast yet (e.g. a fresh
                    -- character, or any member besides the one that just "moved")
                    -- would slip past it. BuffMe_IsCurated checks the OFFICIAL database
                    -- directly, so it still catches this even with zero live-learned
                    -- siblings.
                    if not BuffMeCharDB.globalTypeGroups[tg] and not IsOwnCastableTypeGroup(tg)
                    and not BuffMe_IsCurated(normalAura) then
                        BuffMeCharDB.globalTypeGroups[tg] = true
                        BuffMe_Debug("Global-singleton detected: \"" .. auraName .. "\" moved from " ..
                            otherUnit .. " to " .. unit .. " — typeGroup \"" .. tg .. "\" is now party-wide")
                    end
                    break
                end
            end
        end
        for _, auraName in ipairs(lost) do
            recentlyLost[unit] = { name = auraName, time = GetTime() }
        end

        -- Passive effect-group discovery reads a tooltip for every unregistered buff on
        -- `unit` — far too costly to run per UNIT_AURA in combat (procs/HoTs/DoTs churn
        -- constantly). Skip it in combat; PLAYER_REGEN_ENABLED runs a full catch-up scan on
        -- exit so nothing discovered during the fight is permanently missed.
        if not inCombat then
            BuffMe_ScanPartyForEffectGroups(unit)
        end
        ScheduleRescan()

    elseif event == "SPELLS_CHANGED" then
        -- IsSpellKnown reflects the updated state immediately after this event fires,
        -- so a plain rescan is all that's needed — no spellbook scan required.
        ScheduleRescan()

    elseif event == "PLAYER_TALENT_UPDATE" then
        ScheduleRescan()

    elseif event == "PLAYER_TARGET_CHANGED" then
        if BuffMe_SafeBool(UnitExists("target")) then
            local targetName = SafeUnitName(UnitName("target")) or "?"
            local isPlayer   = BuffMe_SafeBool(UnitIsPlayer("target"))
            local isFriend   = BuffMe_SafeBool(UnitIsFriend("player", "target"))
            BuffMe_Debug("Target → " .. targetName ..
                (isPlayer and " [player]" or " [NPC]") ..
                (isFriend and " [friendly]" or " [hostile]"))
            if isPlayer and isFriend and not inCombat then
                BuffMe_ScanPartyForEffectGroups("target")
            end
        else
            BuffMe_Debug("Target cleared")
        end
        -- CONFIRMED (2026-12-04, user report: 1-2s "lag" between targeting someone and
        -- the suggestion updating): ScheduleRescan() just sets a flag that the OnUpdate
        -- throttle (REFRESH_THROTTLE, 2s) only drains on its next tick -- fine for
        -- burst-prone events (UNIT_AURA storms, roster churn), but a target change is one
        -- deliberate action, not a burst, so batching it the same way just adds latency
        -- with nothing to protect against. BuffMe_ForceRefresh() bypasses the throttle
        -- and recomputes the suggestion immediately, same as a real buff landing does.
        BuffMe_ForceRefresh()

    elseif event == "PLAYER_REGEN_DISABLED" then
        inCombat = true
        BuffMe_Debug("Entered combat — button disabled")
        if BuffMe_SetCombatState then BuffMe_SetCombatState(true) end

    elseif event == "PLAYER_REGEN_ENABLED" then
        inCombat = false
        BuffMe_Debug("Left combat — button re-enabled")
        if BuffMe_SetCombatState then BuffMe_SetCombatState(false) end
        -- Full silent re-baseline FIRST, before any diffing-capable code runs again --
        -- every cache was frozen all fight (UNIT_AURA fully skipped in combat), so this
        -- must resync, not diff, or the next real UNIT_AURA would report everything
        -- that changed mid-fight as one bogus simultaneous gain/loss batch.
        SnapshotPlayerBuffs()
        ResyncTrackedUnitBuffs()
        -- Catch-up: effect-group discovery was skipped for every UNIT_AURA / roster change
        -- during combat. One full-party scan here recovers anything learnable that appeared
        -- on the party mid-fight, then the deferred UI rescan flushes on the next frame.
        BuffMe_ScanPartyForEffectGroups(nil)
        ScheduleRescan()

    elseif event == "UI_ERROR_MESSAGE" then
        local a1, a2 = ...
        -- Some clients fire (message); others fire (errorType, message). Handle both.
        local msg = (type(a2) == "string" and a2 ~= "" and a2)
                 or (type(a1) == "string" and a1 ~= "" and a1)
                 or nil
        -- Log UI errors only when a buff cast is in flight (lastCastAttempt set).
        -- Generic combat errors ("Spell is not ready yet", "Interrupted", etc.) that arrive
        -- when no buff is being cast are noise; the actionable cases always have a lastCastAttempt.
        if lastCastAttempt then
            BuffMe_Debug("UI_ERROR [" .. tostring(a1) ..
                (a2 ~= nil and (", " .. tostring(a2)) or "") .. "]: " .. (msg or "(no string)") ..
                " [after \"" .. (lastCastAttempt.spellName or "?") .. "\"]")
        end
        if lastCastAttempt and IsHarmTargetError(msg) then
            -- Spell requires a hostile target; flag it ineligible permanently.
            if BuffMe_MarkIneligible(lastCastAttempt.spellId, "requires hostile target") then
                ScheduleRescan()
            end
            lastCastAttempt = nil
        elseif lastCastAttempt and IsTrivialTargetError(msg) then
            -- Per-target, not per-spell — any buff would bounce the same way. Exclude the
            -- unit (by GUID) from candidacy for the rest of this session; never persisted.
            -- Secret-Value guard (2026-12-09, see BuffMe_IsTrivialTarget's comment) --
            -- lastCastAttempt.unit can be "target", so UnitGUID can come back secret;
            -- it's used as a trivialTargets table key just below.
            local guid = BuffMe_SafeBool(UnitGUID(lastCastAttempt.unit))
            if guid then
                trivialTargets[guid] = true
                BuffMe_Debug("Marked trivial/unreachable target this session: \"" ..
                    (SafeUnitName(UnitName(lastCastAttempt.unit)) or "?") .. "\"")
                ScheduleRescan()
            end
            lastCastAttempt = nil
        elseif lastCastAttempt and IsInvalidTargetError(msg) then
            -- "Invalid target" can mean many conditions (zone restriction, target state,
            -- faction, etc.) — safe to clear the attempt to stop the retry cascade, but
            -- don't permanently modify the spell DB based on this ambiguous error.
            lastCastAttempt = nil
        elseif lastCastAttempt and IsBouncedError(msg) then
            HandleBouncedCast()
        end

    elseif event == "UNIT_SPELLCAST_SENT" then
        -- Fires for ALL player casts (instant and cast-time) before the server result.
        -- Populates lastCastAttempt for manual buff casts so bounced-error learning works
        -- even when the cast was not initiated by the Buff Me button.
        --
        -- CONFIRMED (2026-11-29): this client's UNIT_SPELLCAST_SENT payload is
        -- (unit, target, castGUID, spellID) -- NOT the old (unit, spellName, rank, target).
        -- There is no spell-name string in the event at all anymore; it must be resolved
        -- from spellID. Misreading the old positions meant `target` (a secret identity
        -- value in combat -- the original crash here) was being used as "spellName", and
        -- `spellID` was landing in a variable named `target`, so every downstream name-based
        -- lookup (nameToKey, debug logging) was silently working with the wrong string.
        --
        -- CONFIRMED (2026-11-29, in-game crash): `target` can be secret even while
        -- inCombat is still false by BuffMe's own tracking -- hit casting "Judgement" at
        -- the very start of a pull (secrecy here tracks the target's own nature, e.g.
        -- hostile, not BuffMe's combat-state flag/timing). The inCombat gate below is
        -- still correct to keep (BuffMe does no cast-tracking at all in combat by
        -- design), but it does NOT make guarding `target` itself optional.
        if inCombat then return end
        local unit, target, castGUID, spellID = ...
        local targetWasSecret = false
        if target ~= nil and issecretvalue and issecretvalue(target) then
            target = nil
            targetWasSecret = true
        end
        local spellName = spellID and BuffMe_GetSpellInfoCompat(spellID)
        if unit == "player" and spellName then
            if not lastCastAttempt or lastCastAttempt.spellName ~= spellName then
                local targetUnit = nil
                -- CONFIRMED (2026-11-29): this client's `target` string (e.g. "Handsome
                -- Neaves") includes a surname that UnitName() doesn't ("Handsome") -- a
                -- plain string compare against UnitName("player") silently fails on every
                -- self-targeted cast, which then misroutes through the open-world "target"
                -- fallback below and makes the self-only-redirect heuristic wrongly fire
                -- (every normally-shareable Blessing got tagged selfOnly=true this way).
                -- Checking UnitIsUnit first sidesteps name formatting entirely.
                if BuffMe_SafeBool(UnitExists("target")) and BuffMe_SafeBool(UnitIsUnit("target", "player")) then
                    targetUnit = "player"
                end
                if not targetUnit and target then
                    for _, u in ipairs({"player","party1","party2","party3","party4"}) do
                        if UnitExists(u) and UnitName(u) == target then
                            targetUnit = u; break
                        end
                    end
                end
                -- Self-casts with no live "target" unit arrive as the player's own name or
                -- an empty string -- the UnitIsUnit check above can't help here since there's
                -- no unit token to test, so this name compare (with its surname caveat) is
                -- the best available fallback. Skipped when target was secret rather than
                -- genuinely absent: per this client's established Secret Value handling,
                -- "unresolvable" means exclude/skip, not assume true (self) -- a secret
                -- target is exactly the case the UnitIsUnit check above already would have
                -- caught if it really was "player", so falling through here would mean
                -- guessing wrong for an actual hostile/other-unit cast instead.
                if not targetUnit and not targetWasSecret
                and (not target or target == "" or target == UnitName("player")) then
                    targetUnit = "player"
                end
                -- Open-world friendly targets (not in party) — use the "target" unit token
                -- so UnitBuff scans still work. Skip hostile targets to avoid tracking damage casts.
                if not targetUnit and BuffMe_SafeBool(UnitExists("target")) and BuffMe_SafeBool(UnitIsFriend("player", "target")) then
                    targetUnit = "target"
                end
                if targetUnit then
                    local dbKey = BuffMeCharDB and BuffMeCharDB.nameToKey and BuffMeCharDB.nameToKey[spellName]
                    lastCastAttempt = { spellId = dbKey or spellID, unit = targetUnit, spellName = spellName }
                    BuffMe_Debug("Cast sent: \"" .. spellName .. "\" → " .. targetUnit ..
                        (target and target ~= "" and (" (\"" .. target .. "\")") or ""))
                end
            end
        end

    elseif event == "UNIT_SPELLCAST_SUCCEEDED" then
        -- CONFIRMED (2026-11-29): this client's UNIT_SPELLCAST_SUCCEEDED payload is
        -- (unit, castGUID, spellID) -- NOT the old (unit, spellName, rank, lineID, spellId).
        -- Misreading the old positions meant `castGUID` (a "Cast-3-..." string, never a
        -- real spell name) was stored as pendingCast.name, so it could never equal any
        -- real aura name in the UNIT_AURA handler's `auraName == pendingCast.name` check --
        -- every successful buff cast silently failed to register into BuffMeCharDB.spells
        -- (visible in-game as "Candidate spell group" debug lines that never promote to a
        -- castable entry, and GetNextCast always reporting an empty DB).
        if inCombat then return end
        local unit, castGUID, spellID = ...
        local spellName = spellID and BuffMe_GetSpellInfoCompat(spellID)
        if unit == "player" and spellName then
            BuffMe_Debug("Cast succeeded: \"" .. spellName .. "\"" ..
                (spellID and (" (ID " .. spellID .. ")") or " (no ID in event)"))
            -- Anchor every CLEU-replacement heuristic (registration, self-only, group-cast,
            -- global-singleton) to this confirmed cast. Always queue it — with CLEU gone,
            -- UNIT_AURA is now the only confirmation source for every spell, not just
            -- previously-"CLEU-less" ones.
            nextCastInstanceId = nextCastInstanceId + 1
            pendingCast = {
                name      = spellName,
                spellId   = spellID,
                targetUnit = lastCastAttempt and lastCastAttempt.unit,
                startTime = GetTime(),
                instanceId = nextCastInstanceId,
            }
        end
    end
end)

-- Called by the UI button's PreClick handler to prepare the next cast.
-- Sets lastCastAttempt and logs intent; returns (spellName, targetUnit) so the
-- button's SecureActionButtonTemplate can perform the actual cast via attributes
-- (CastSpellByName/ID are protected functions on every WoW client, not an
-- Ascension-specific restriction — this pattern is unchanged on this client).
-- Returns (nil, nil) when there is nothing to cast.
function BuffMe_PrepareCast()
    if inCombat then
        DEFAULT_CHAT_FRAME:AddMessage("|cff00ccff[Buff Me]|r Cannot buff while in combat.")
        return nil, nil
    end

    local spellId, targetUnit = BuffMe_GetNextCast()
    if not spellId or not targetUnit then
        if not BuffMeCharDB or not next(BuffMeCharDB.spells) then
            DEFAULT_CHAT_FRAME:AddMessage(
                "|cff00ccff[Buff Me]|r Spell database is empty — cast your buff spells so Buff Me can learn them.")
            BuffMe_Debug("PrepareCast: spell DB empty")
        else
            local knownSpells = BuffMe_GetKnownBuffSpells()
            if #knownSpells == 0 then
                BuffMe_Debug("PrepareCast: no eligible spells on current spec (DB has " ..
                    (function() local n=0; for _ in pairs(BuffMeCharDB.spells) do n=n+1 end; return n end)() ..
                    " entries, all filtered)")
                DEFAULT_CHAT_FRAME:AddMessage(
                    "|cff00ccff[Buff Me]|r No eligible buff spells known on current spec.")
            else
                BuffMe_Debug("PrepareCast: all candidates buffed (" .. #knownSpells .. " spell(s) available)")
                DEFAULT_CHAT_FRAME:AddMessage("|cff00ccff[Buff Me]|r All party members are buffed!")
            end
        end
        RefreshUI()
        return nil, nil
    end

    local entry = BuffMe_GetSpell(spellId)
    if not entry then return nil, nil end

    BuffMe_Debug("Casting: \"" .. entry.name .. "\" on " .. targetUnit)
    local attempt = { spellId = spellId, unit = targetUnit, spellName = entry.name }
    lastCastAttempt = attempt

    -- Some spells that require a party-member target don't return a UI_ERROR when cast
    -- on a non-party friendly "target" — the server silently rejects the target instead
    -- of failing the cast, so the client falls back to a manual targeting cursor instead
    -- of reporting an error. Left alone, that cursor stays live and fires the spell at
    -- whatever unit the player clicks next (e.g. the next party member). Detect this via
    -- a "nothing happened" timeout: if nothing has resolved lastCastAttempt a second later
    -- AND the targeting cursor is still up, mark the spell party-only so future casts never
    -- offer this target for it again.
    if targetUnit == "target" then
        C_Timer.After(1, function()
            if lastCastAttempt == attempt and SpellIsTargeting() then
                BuffMe_Debug("No-op timeout: \"" .. entry.name ..
                    "\" left a targeting cursor active after casting on non-party target " ..
                    targetUnit .. " — marked party-only")
                if BuffMe_MarkPartyOnly(spellId) then
                    ScheduleRescan()
                end
                DEFAULT_CHAT_FRAME:AddMessage("|cff00ccff[Buff Me]|r \"" .. entry.name ..
                    "\" requires a party member — press Escape or right-click to clear the " ..
                    "pending target cursor. It won't be suggested for this target again.")
                lastCastAttempt = nil
            end
        end)
    end

    -- CONFIRMED (2026-11-29): attributes set correctly (type=spell, spell=<name>,
    -- unit=player) via SetAttribute but the secure click dispatch still doesn't cast --
    -- no error, nothing happens. Returning the numeric spellId instead of the name
    -- string when one is known, so the secure button's "spell" attribute gets an ID
    -- rather than a name -- every other API on this client (C_Spell, C_Item, ...) has
    -- turned out to be ID-first/ID-only, so untested name-based secure resolution is the
    -- most likely remaining culprit.
    local spellIdentifier = (type(entry.spellId) == "number" and entry.spellId) or entry.name
    return spellIdentifier, targetUnit
end
