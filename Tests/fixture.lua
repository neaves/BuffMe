-- Turns a declarative test-case table (see cases/*.lua for examples, and the Tests
-- plan for the full schema) into mock world state (WowMock.world) plus a fresh,
-- per-test BuffMeCharDB -- everything BuffMe_GetNextCast() reads.
--
-- Must be dofile'd AFTER wow_mock.lua and SpellDB.lua (needs WowMock + the real,
-- global BuffMe_OfficialDB table).

Fixture = {}

local PARTY_TOKENS = { "party1", "party2", "party3", "party4" }

-- An aura entry in a case may be a plain string (shorthand) or a {name=, caster=,
-- duration=, count=} table. `defaultCaster` applies only to the shorthand form.
local function normalizeAuraList(list, defaultCaster)
    local out = {}
    for _, entry in ipairs(list or {}) do
        if type(entry) == "string" then
            out[#out + 1] = { name = entry, caster = defaultCaster }
        else
            out[#out + 1] = {
                name     = entry.name,
                caster   = entry.caster or defaultCaster,
                duration = entry.duration,
                count    = entry.count,
            }
        end
    end
    return out
end

local function powerTypeFor(label)
    -- 0 == Mana in the real UnitPowerType enum; anything else means "not a mana user"
    -- (optimizer.lua only ever checks `~= 0`, so a real value here doesn't matter).
    if label == nil or label == "mana" then return 0 end
    return 1
end

local function buildUnit(def, defaults)
    defaults = defaults or {}
    return {
        name      = def.name or defaults.name,
        level     = def.level or defaults.level,
        isPlayer  = def.isPlayer,
        friendly  = (def.friendly == nil) and true or def.friendly,
        canAttack = def.canAttack or false,
        powerType = powerTypeFor(def.powerType),
        guid      = def.guid,
        identity  = def.sameAsPartyUnit,
        auras     = normalizeAuraList(def.auras, defaults.defaultCaster),
    }
end

-- Resolve a list of SPELL display names (what you'd see in the spellbook, e.g.
-- "Blessing of Might" or "Stoneskin Totem") against the real, curated
-- BuffMe_OfficialDB[""].spells table, pulling in EVERY rank entry that shares that
-- spell name (so downranking test cases work without hand-listing every spellId).
-- Matched against `entry.name`, NOT `entry.auraName` -- those are usually identical,
-- but NOT for totems (the spell "Stoneskin Totem" grants an aura just named
-- "Stoneskin") -- knownSpellNames means "spells the player has learned," which is a
-- `name` concept, not an `auraName` one. Returns a fresh BuffMeCharDB.spells-shaped
-- table.
local function resolveKnownSpells(names)
    local official = BuffMe_OfficialDB[""]
    local wanted = {}
    for _, n in ipairs(names or {}) do wanted[n] = true end
    local spells = {}
    for spellId, entry in pairs(official.spells) do
        if wanted[entry.name] then
            local copy = {}
            for k, v in pairs(entry) do copy[k] = v end
            spells[spellId] = copy
        end
    end
    return spells
end

-- Build the per-test BuffMeCharDB. auraToTypeGroup is always copied in full from the
-- real official DB (it's pure name->category classification data, safe and correct to
-- include wholesale regardless of which spells the player personally knows -- this is
-- what lets a FOREIGN caster's Blessing of Wisdom/Kings resolve into the same
-- "blessings" typeGroup as the player's own Might, exactly like BuffMe_LoadOfficialDB
-- does in the real addon).
local function buildCharDB(case)
    local official = BuffMe_OfficialDB[""]
    local auraToTypeGroup = {}
    for k, v in pairs(official.auraToTypeGroup) do auraToTypeGroup[k] = v end

    return {
        spells             = resolveKnownSpells(case.player and case.player.knownSpellNames),
        auraToTypeGroup    = auraToTypeGroup,
        effectGroups       = case.effectGroups or {},
        spellToPlayerGroup = case.spellToPlayerGroup or {},
        spellToTargetGroup = case.spellToTargetGroup or {},
        targetGroupMembers = case.targetGroupMembers or {},
        globalTypeGroups   = case.globalTypeGroups or {},
        nameToKey          = {},
        lastCastForGroup   = case.lastCastForGroup or {},
    }
end

-- Applies `case` to WowMock.world and rebuilds the global BuffMeCharDB. Call once per
-- test case, after WowMock.reset().
function Fixture.Apply(case)
    WowMock.reset()
    local world = WowMock.world

    local player = case.player or {}
    world.units["player"] = buildUnit(player, {
        name = player.name or "Handsome Neaves", level = player.level or 60,
        defaultCaster = "player",
    })
    world.units["player"].guid = world.units["player"].guid or "player-guid"

    for i, partyDef in ipairs(case.party or {}) do
        local token = PARTY_TOKENS[i]
        assert(token, "fixture: at most 4 party members supported (party1-party4)")
        world.units[token] = buildUnit(partyDef, {
            defaultCaster = "other",
        })
        world.units[token].guid = world.units[token].guid or (token .. "-guid")
    end

    if case.target then
        world.units["target"] = buildUnit(case.target, {
            defaultCaster = "other",
        })
        world.units["target"].guid = world.units["target"].guid or "target-guid"
    end

    world.inCombat = case.inCombat or false
    for _, token in ipairs(case.outOfRange or {}) do
        world.outOfRange[token] = true
    end
    for _, token in ipairs(case.trivial or {}) do
        world.trivial[token] = true
    end

    BuffMeCharDB = buildCharDB(case)
end

-- Resolves (spellId, unit) returned by BuffMe_GetNextCast() against `expect` (see
-- cases/*.lua schema). Returns true/false plus a human-readable reason for a failure.
function Fixture.Check(expect, spellId, unit)
    if expect == nil then
        if spellId == nil and unit == nil then return true end
        local entry = spellId and BuffMeCharDB.spells[spellId]
        return false, string.format("expected no suggestion, got %s on %s",
            entry and entry.name or tostring(spellId), tostring(unit))
    end

    if spellId == nil then
        return false, string.format("expected %s on %s, got no suggestion",
            expect.auraName, expect.unit)
    end

    local entry = BuffMeCharDB.spells[spellId]
    if not entry then
        return false, string.format("expected %s on %s, got unknown spellId %s",
            expect.auraName, expect.unit, tostring(spellId))
    end

    if entry.auraName ~= expect.auraName or unit ~= expect.unit then
        return false, string.format("expected %s on %s, got %s on %s",
            expect.auraName, expect.unit, entry.name, tostring(unit))
    end

    if expect.spellRank and entry.spellRank ~= expect.spellRank then
        return false, string.format("expected %s rank %s on %s, got rank %s (spellId %s)",
            expect.auraName, tostring(expect.spellRank), expect.unit,
            tostring(entry.spellRank), tostring(spellId))
    end

    return true
end
