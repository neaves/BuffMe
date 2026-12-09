-- Priest: Fortitude/Prayer of Fortitude, Divine Spirit/Prayer of Spirit (manaOnly),
-- Inner Fire (selfOnly), Shadow Protection/Prayer of Shadow Protection.
--
-- NOTE (found while writing these, not fixed as part of this task): `IsBestRankFor`
-- in optimizer.lua returns `true` immediately for any entry with no `spellRank` field
-- (`if not entry.spellRank then return true end`), which short-circuits BEFORE the
-- `minTargetLevel` check below it. Every "Prayer of X" / "Greater X" groupCast entry
-- in SpellDB.lua has a `minTargetLevel` set but no `spellRank` -- so that level floor
-- is silently never enforced for any groupCast spell, and a known groupCast sibling
-- unconditionally wins over its single-target ranks the instant it's known, regardless
-- of anyone's actual level. The cases below assert this AS CURRENT BEHAVIOR (not
-- asserting it's correct) so a future fix to this gap shows up as an intentional test
-- change, not a silent regression.
local presets = dofile("Tests/cases/presets.lua")

return {
    {
        -- Thresholds corrected 2026-12-08 (see SpellDB.lua): a rank's floor is its
        -- OWN learn level minus 10 -- rank 4 (learned at 36) floors at 26, so a
        -- level-30 target qualifies for rank 4.
        name = "Fortitude downranking: level-30 target gets rank 4 (not rank 5)",
        player = { knownSpellNames = { "Power Word: Fortitude" }, auras = { "Power Word: Fortitude" } },
        target = { name = "Mid Level Target", level = 30 },
        expect = { auraName = "Power Word: Fortitude", unit = "target", spellRank = 4 },
    },
    {
        name = "known Prayer of Fortitude always wins over single-target rank, cast on player",
        player = { knownSpellNames = presets.PRIEST_FORTITUDE },
        party = { { name = "Chokle", level = 60 } },
        expect = { auraName = "Prayer of Fortitude", unit = "player" },
    },
    {
        -- Thresholds corrected 2026-12-08: rank 3 (learned at 50) floors at
        -- 50-10=40, so a level-45 target qualifies for rank 3.
        name = "Divine Spirit downranking: level-45 mana target gets rank 3",
        player = { knownSpellNames = { "Divine Spirit" }, auras = { "Divine Spirit" } },
        target = { name = "Mana Target", level = 45, powerType = "mana" },
        expect = { auraName = "Divine Spirit", unit = "target", spellRank = 3 },
    },
    {
        name = "Divine Spirit is manaOnly -> no suggestion for a non-mana target",
        player = { knownSpellNames = { "Divine Spirit" }, auras = { "Divine Spirit" } },
        target = { name = "Rogue Target", level = 60, powerType = "other" },
        expect = nil,
    },
    {
        -- Rank 1's own floor is 30-10=20 (NOT "no floor" -- unlike Blessing of
        -- Might/Mark of the Wild/etc. whose rank 1 learn level is low enough that
        -- subtracting 10 goes negative, Divine Spirit's rank 1 is learned at 30, so
        -- it keeps a real floor). A level-20 mana target exactly meets it.
        name = "Divine Spirit rank 1's own floor (20) is exactly met at level 20",
        player = { knownSpellNames = { "Divine Spirit" }, auras = { "Divine Spirit" } },
        target = { name = "Low Level Target", level = 20, powerType = "mana" },
        expect = { auraName = "Divine Spirit", unit = "target", spellRank = 1 },
    },
    {
        -- One level below that floor, even rank 1 is suppressed -- Divine Spirit has
        -- no lower rank to fall back to.
        name = "Divine Spirit: target below rank 1's own floor gets no suggestion",
        player = { knownSpellNames = { "Divine Spirit" }, auras = { "Divine Spirit" } },
        target = { name = "Too Low Target", level = 19, powerType = "mana" },
        expect = nil,
    },
    {
        name = "known Prayer of Spirit always wins over single-target rank, cast on player",
        player = { knownSpellNames = presets.PRIEST_SPIRIT },
        party = { { name = "Chokle", level = 60, powerType = "mana" } },
        expect = { auraName = "Prayer of Spirit", unit = "player" },
    },
    {
        name = "Inner Fire: selfOnly spell suggested for player, not target",
        player = { knownSpellNames = presets.PRIEST_INNERFIRE },
        target = { name = "Bystander", level = 60 },
        expect = { auraName = "Inner Fire", unit = "player" },
    },
    {
        -- Thresholds corrected 2026-12-08: rank 3 (learned at 56) floors at
        -- 56-10=46, so a level-50 target qualifies for rank 3.
        name = "Shadow Protection downranking: level-50 target gets rank 3",
        player = { knownSpellNames = { "Shadow Protection" }, auras = { "Shadow Protection" } },
        target = { name = "Mid Level Target", level = 50 },
        expect = { auraName = "Shadow Protection", unit = "target", spellRank = 3 },
    },
    {
        name = "known Prayer of Shadow Protection always wins over single-target rank, cast on player",
        player = { knownSpellNames = presets.PRIEST_SHADOWPROT },
        party = { { name = "Chokle", level = 60 } },
        expect = { auraName = "Prayer of Shadow Protection", unit = "player" },
    },
}
