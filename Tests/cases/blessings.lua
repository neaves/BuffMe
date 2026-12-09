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
        -- CORRECTED 2026-12-08 (real minTargetLevel formula, see SpellDB.lua's own
        -- comment): a rank's floor is ITS OWN learn level minus 10 -- rank 2
        -- (learned at 12) floors at 2, so a level-10 target qualifies for rank 2,
        -- not rank 1.
        name = "downranking: level-10 target gets Blessing of Might rank 2 (not rank 3)",
        player = { knownSpellNames = { "Blessing of Might" }, auras = { "Blessing of Might" } },
        target = { name = "Low Level Target", level = 10 },
        expect = { auraName = "Blessing of Might", unit = "target", spellRank = 2 },
    },
    {
        -- Rank 1 (learned at 4) floors at 4-10=-6, i.e. no floor at all -- it is
        -- never suppressed, confirmed live (user could always cast the lowest
        -- rank). A level-1 target still gets rank 1, not "no suggestion". (Not
        -- every spell's rank 1 is floor-less this way -- e.g. Divine Spirit's rank
        -- 1 is learned at 30, so 30-10=20 is a real floor -- see priest.lua.)
        name = "rank 1's own floor goes negative: even a level-1 target gets Blessing of Might rank 1",
        player = { knownSpellNames = { "Blessing of Might" }, auras = { "Blessing of Might" } },
        target = { name = "Minimum Level Target", level = 1 },
        expect = { auraName = "Blessing of Might", unit = "target", spellRank = 1 },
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
