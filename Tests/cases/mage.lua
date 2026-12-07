-- Mage: Arcane Intellect/Arcane Brilliance, Mage/Frost/Ice/Molten Armor (selfOnly).
-- See priest.lua's note on the groupCast/minTargetLevel gap -- Arcane Brilliance hits
-- the same gap, asserted here as current behavior.
local presets = dofile("Tests/cases/presets.lua")

local cases = {
    {
        name = "Arcane Intellect downranking: level-35 target gets rank 3",
        player = { knownSpellNames = { "Arcane Intellect" }, auras = { "Arcane Intellect" } },
        target = { name = "Mid Level Target", level = 35 },
        expect = { auraName = "Arcane Intellect", unit = "target", spellRank = 3 },
    },
    {
        name = "known Arcane Brilliance always wins over single-target rank, cast on player",
        player = { knownSpellNames = presets.MAGE_BRILLIANCE },
        party = { { name = "Chokle", level = 60 } },
        expect = { auraName = "Arcane Brilliance", unit = "player" },
    },
}

for _, spellName in ipairs(presets.MAGE_ARMOR) do
    cases[#cases + 1] = {
        name = spellName .. ": selfOnly armor suggested for player, not target",
        player = { knownSpellNames = { spellName } },
        target = { name = "Bystander", level = 60 },
        expect = { auraName = spellName, unit = "player" },
    }
end

return cases
