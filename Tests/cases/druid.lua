-- Druid: Mark of the Wild/Gift of the Wild, Thorns.
-- See priest.lua's note on the groupCast/minTargetLevel gap -- Gift of the Wild hits
-- the same gap. Thorns hits a related, broader version of the same gap: ANY entry
-- with no `spellRank` field at all (not just groupCast ones) skips the minTargetLevel
-- check entirely in `IsBestRankFor` (`if not entry.spellRank then return true end` is
-- the function's first line) -- so Thorns' own `minTargetLevel = 6` is never actually
-- enforced. Asserted below as current behavior, not as correct behavior.
local presets = dofile("Tests/cases/presets.lua")

return {
    {
        name = "Mark of the Wild downranking: level-25 target gets rank 3",
        player = { knownSpellNames = { "Mark of the Wild" }, auras = { "Mark of the Wild" } },
        target = { name = "Mid Level Target", level = 25 },
        expect = { auraName = "Mark of the Wild", unit = "target", spellRank = 3 },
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
        name = "Thorns: minTargetLevel=6 is NOT enforced (no spellRank field) -- documents the gap",
        player = { knownSpellNames = presets.DRUID_THORNS, auras = { "Thorns" } },
        target = { name = "Very Low Level Target", level = 5 },
        expect = { auraName = "Thorns", unit = "target" },
    },
}
