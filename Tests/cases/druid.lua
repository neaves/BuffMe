-- Druid: Mark of the Wild/Gift of the Wild, Thorns.
-- See priest.lua's note on the groupCast/minTargetLevel gap -- Gift of the Wild hits
-- the same gap (IsBestRankFor short-circuits `true` for any entry with no `spellRank`
-- field, before ever checking `minTargetLevel`). Thorns is a SEPARATE, non-bug case:
-- its own learn level (6) minus 10 goes negative, so it has no `minTargetLevel` field
-- at all in SpellDB.lua by design (see the 2026-12-08 minTargetLevel-formula
-- correction) -- it's genuinely floor-less, not a bug being silently ignored.
local presets = dofile("Tests/cases/presets.lua")

return {
    {
        -- Thresholds corrected 2026-12-08: rank 4 (learned at 30) floors at
        -- 30-10=20, so a level-25 target qualifies for rank 4.
        name = "Mark of the Wild downranking: level-25 target gets rank 4",
        player = { knownSpellNames = { "Mark of the Wild" }, auras = { "Mark of the Wild" } },
        target = { name = "Mid Level Target", level = 25 },
        expect = { auraName = "Mark of the Wild", unit = "target", spellRank = 4 },
    },
    {
        name = "known Gift of the Wild always wins over single-target rank, cast on player",
        player = { knownSpellNames = presets.DRUID_WILD },
        party = { { name = "Chokle", level = 60 } },
        expect = { auraName = "Gift of the Wild", unit = "player" },
    },
    {
        name = "Thorns missing on target -> suggested",
        player = { knownSpellNames = presets.DRUID_THORNS, auras = { "Thorns" } },
        target = { name = "Bystander", level = 60 },
        expect = { auraName = "Thorns", unit = "target" },
    },
    {
        name = "Thorns has no floor (own learn level 6 minus 10 is negative) -- works on any level",
        player = { knownSpellNames = presets.DRUID_THORNS, auras = { "Thorns" } },
        target = { name = "Very Low Level Target", level = 5 },
        expect = { auraName = "Thorns", unit = "target" },
    },
}
