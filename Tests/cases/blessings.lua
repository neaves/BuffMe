-- Blessing of Might/Wisdom/Kings: presence/coverage, the additive-per-caster rule,
-- downranking, manaOnly gating, and the two real bugs fixed this session
-- (`6fc817a` out-of-range false-exclusion, `b7fc2ac` the Kings-always-wins tie-break).
local presets = dofile("Tests/cases/presets.lua")

return {
    {
        name = "unbuffed target, all three known -> default tie-break picks Kings",
        player = { knownSpellNames = presets.PALADIN_BLESSINGS, auras = { "Blessing of Kings" } },
        target = { name = "Fresh Target", level = 60 },
        expect = { auraName = "Blessing of Kings", unit = "target" },
    },
    {
        -- REGRESSION (b7fc2ac): before this fix, BuffMe always suggested Kings here,
        -- ignoring that Kings+Wisdom were already present and Might was the one
        -- actually-missing effect. See project memory 2026-12-07 "blessings" session.
        name = "target already has Kings+Wisdom (foreign) -> suggest missing Might",
        player = { knownSpellNames = presets.PALADIN_BLESSINGS, auras = { "Blessing of Kings" } },
        target = {
            name = "Cupa Mortis", level = 60,
            auras = {
                { name = "Blessing of Wisdom", caster = "other" },
                { name = "Blessing of Kings",  caster = "other" },
            },
        },
        expect = { auraName = "Blessing of Might", unit = "target" },
    },
    {
        name = "target has Kings only (foreign), mana user -> missing Wisdom beats missing Might",
        player = { knownSpellNames = presets.PALADIN_BLESSINGS, auras = { "Blessing of Kings" } },
        target = {
            name = "Mana Target", level = 60, powerType = "mana",
            auras = { { name = "Blessing of Kings", caster = "other" } },
        },
        expect = { auraName = "Blessing of Wisdom", unit = "target" },
    },
    {
        name = "target has Kings only (foreign), non-mana user -> Wisdom filtered, suggest Might",
        player = { knownSpellNames = presets.PALADIN_BLESSINGS, auras = { "Blessing of Kings" } },
        target = {
            name = "Rogue Target", level = 60, powerType = "other",
            auras = { { name = "Blessing of Kings", caster = "other" } },
        },
        expect = { auraName = "Blessing of Might", unit = "target" },
    },
    {
        name = "target has Might only (foreign) -> missing Kings beats missing Wisdom",
        player = { knownSpellNames = presets.PALADIN_BLESSINGS, auras = { "Blessing of Kings" } },
        target = {
            name = "Might-Only Target", level = 60,
            auras = { { name = "Blessing of Might", caster = "other" } },
        },
        expect = { auraName = "Blessing of Kings", unit = "target" },
    },
    {
        -- Documents current, deliberate design (2026-12-05): blessings are additive
        -- per-caster, so even with all three foreign effects already present, our own
        -- cast is still offered -- not asserting this is ideal, just locking in the
        -- actual current behavior so a future change here is a deliberate decision.
        name = "all three blessings already present (foreign) -> still offers our own (Kings)",
        player = { knownSpellNames = presets.PALADIN_BLESSINGS, auras = { "Blessing of Kings" } },
        target = {
            name = "Fully Blessed Target", level = 60,
            auras = {
                { name = "Blessing of Might",  caster = "other" },
                { name = "Blessing of Wisdom", caster = "other" },
                { name = "Blessing of Kings",  caster = "other" },
            },
        },
        expect = { auraName = "Blessing of Kings", unit = "target" },
    },
    {
        name = "player's own prior cast covers the whole typeGroup, not just that one spell",
        player = { knownSpellNames = presets.PALADIN_BLESSINGS, auras = { "Blessing of Might" } },
        target = {
            name = "Already Attended Target", level = 60,
            auras = { { name = "Blessing of Kings", caster = "player" } },
        },
        expect = nil,
    },
    {
        name = "downranking: level-10 target gets Blessing of Might rank 1, not suppressed",
        player = { knownSpellNames = { "Blessing of Might" }, auras = { "Blessing of Might" } },
        target = { name = "Low Level Target", level = 10 },
        expect = { auraName = "Blessing of Might", unit = "target", spellRank = 1 },
    },
    {
        name = "suppression: target below even rank 1's level floor gets no suggestion",
        player = { knownSpellNames = { "Blessing of Might" }, auras = { "Blessing of Might" } },
        target = { name = "Too Low Target", level = 3 },
        expect = nil,
    },
    {
        -- REGRESSION (6fc817a / the CanCastSpellOnUnit redesign): an out-of-range
        -- party member must not permanently block a different, reachable member's
        -- own missing buff.
        name = "out-of-range party1 doesn't block reachable party2's suggestion",
        player = { knownSpellNames = presets.PALADIN_BLESSINGS, auras = { "Blessing of Might" } },
        party = {
            { name = "Chokle",  level = 60 },
            { name = "Ester",   level = 60 },
        },
        outOfRange = { "party1" },
        expect = { auraName = "Blessing of Kings", unit = "party2" },
    },
    {
        name = "equal-priority tie between two unbuffed party members resolves to iteration order",
        player = { knownSpellNames = presets.PALADIN_BLESSINGS, auras = { "Blessing of Might" } },
        party = {
            { name = "Chokle", level = 60 },
            { name = "Ester",  level = 60 },
        },
        expect = { auraName = "Blessing of Kings", unit = "party1" },
    },
}
