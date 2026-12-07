-- Minimal mock WoW API surface for running BuffMe's optimizer.lua standalone under
-- plain Lua (no WoW client). Scope is deliberately narrow: only what optimizer.lua
-- itself calls, plus thin reimplementations of the handful of BuffMe.lua/spells.lua
-- helper functions it depends on (BuffMe_SafeBool, BuffMe_UnitBuffCompat, etc.) -- see
-- Tests plan (abundant-fluttering-patterson.md) for why those are reimplemented here
-- rather than loading the real BuffMe.lua/spells.lua (which would require mocking
-- GameTooltip/CreateFrame/the live spellbook API just to get them to load).
--
-- Usage: dofile this once, then call WowMock.reset() before each test case, then
-- populate WowMock.world via fixture.lua before calling BuffMe_GetNextCast().

WowMock = {}

WowMock.world = {
    units      = {},   -- [unitToken] = { name, level, isPlayer, friendly, canAttack,
                        --                 powerType, guid, identity, auras = { {name,caster}, ... } }
    inCombat   = false,
    outOfRange = {},    -- set: [unitToken] = true
    trivial    = {},    -- set: [unitToken] = true
    verbose    = false, -- set true to see BuffMe_Debug output while debugging a case
}

function WowMock.reset()
    WowMock.world.units      = {}
    WowMock.world.inCombat   = false
    WowMock.world.outOfRange = {}
    WowMock.world.trivial    = {}
end

local function unitRec(unit)
    return WowMock.world.units[unit]
end

-- ===== WoW global API, exactly the surface optimizer.lua calls =====

function UnitExists(unit)
    local u = unitRec(unit)
    return u ~= nil
end

function UnitName(unit)
    local u = unitRec(unit)
    return u and u.name or nil
end

function UnitIsDeadOrGhost(unit)
    local u = unitRec(unit)
    return u and (u.dead or false) or false
end

function UnitIsPlayer(unit)
    local u = unitRec(unit)
    if not u then return false end
    if u.isPlayer == nil then return true end
    return u.isPlayer
end

function UnitIsFriend(_, unitB)
    local u = unitRec(unitB)
    if not u then return false end
    if u.friendly == nil then return true end
    return u.friendly
end

function UnitCanAttack(_, unitB)
    local u = unitRec(unitB)
    if not u then return false end
    return u.canAttack or false
end

local function identityOf(unit)
    local u = unitRec(unit)
    if not u then return unit end
    return u.identity or unit
end

function UnitIsUnit(unitA, unitB)
    return identityOf(unitA) == identityOf(unitB)
end

function UnitLevel(unit)
    local u = unitRec(unit)
    return u and u.level or nil
end

function UnitPowerType(unit)
    local u = unitRec(unit)
    return u and u.powerType or 0
end

function UnitGUID(unit)
    local u = unitRec(unit)
    return u and u.guid or nil
end

function InCombatLockdown()
    return WowMock.world.inCombat or false
end

C_Spell = {
    IsSpellInRange = function(spellId, unit)
        if WowMock.world.outOfRange[unit] then return false end
        return true
    end,
}

function GetTime()
    return os.clock()
end

function date(fmt)
    return os.date(fmt)
end

-- ===== Thin reimplementations of BuffMe.lua / spells.lua helpers =====
-- (See Tests plan for why these are reimplemented rather than loading the real files.)

function BuffMe_SafeBool(v)
    return v
end

function BuffMe_Debug(msg)
    if WowMock.world.verbose then
        print("  [debug] " .. tostring(msg))
    end
end

function BuffMe_IsTrivialTarget(unit)
    return WowMock.world.trivial[unit] or false
end

-- Real BuffMe_UnitBuffCompat is a pcall-wrapped passthrough to
-- C_UnitAuras.GetAuraDataByIndex; we bypass that entirely and read straight from the
-- fixture's per-unit aura list. Returns the legacy 9-value tuple real callers expect;
-- `unitCaster` (slot 8) is the only field optimizer.lua actually branches on.
function BuffMe_UnitBuffCompat(unit, index)
    local u = unitRec(unit)
    if not u or not u.auras then return nil end
    local aura = u.auras[index]
    if not aura then return nil end
    return aura.name, nil, nil, aura.count, nil, aura.duration or 0, nil, aura.caster, nil
end

function BuffMe_GetNumTrackingTypesCompat()
    return 0
end

function BuffMe_GetTrackingInfoCompat(_)
    return nil
end

function BuffMe_NormalizeName(name)
    if not name then return "" end
    return name:lower():gsub("[^%a%d]", "")
end

function BuffMe_GetPreferredSpellKey(typeGroup, targetName)
    local byGroup = BuffMeCharDB and BuffMeCharDB.lastCastForGroup and BuffMeCharDB.lastCastForGroup[typeGroup]
    return byGroup and byGroup[targetName] or nil
end

function BuffMe_GetSpell(spellId)
    return BuffMeCharDB and BuffMeCharDB.spells[spellId] or nil
end

-- Real BuffMe_GetKnownBuffSpells also checks IsSpellKnown/IsSpellHarmful/GetSpellCooldown
-- (live spellbook state) -- for a fixture-driven harness, "known" is simply "present in
-- this test's BuffMeCharDB.spells and not flagged ineligible" (ineligible spells, e.g.
-- the Seals, are deliberately excluded from auto-suggestion in the real addon too).
function BuffMe_GetKnownBuffSpells()
    local known = {}
    for spellId, entry in pairs(BuffMeCharDB.spells) do
        if not entry.ineligible then
            local copy = {}
            for k, v in pairs(entry) do copy[k] = v end
            copy.spellId = spellId
            known[#known + 1] = copy
        end
    end
    return known
end

-- Not exercised by any test case yet (requires BuffMeCharDB.effectGroups to be
-- non-empty, which no current fixture populates) -- stubbed so the file loads cleanly
-- if a future case does populate effectGroups.
function BuffMe_FindEffectGroup(_)
    return nil
end

function BuffMe_RegisterAuraInTypeGroup(_, _) end
function BuffMe_RegisterInEffectGroup(_, _, _, _, _) end

function BuffMe_IsCuratedTypeGroup(_)
    return false
end
