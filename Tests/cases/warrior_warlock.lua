-- Warrior Shouts (single-target like Blessings, no selfOnly flag -- see SpellDB.lua's
-- own comment on why) and Warlock Armor (selfOnly, like Paladin Auras).
local presets = dofile("Tests/cases/presets.lua")

local cases = {
    {
        name = "Battle Shout missing on party member -> suggested",
        player = { knownSpellNames = { "Battle Shout" }, auras = { "Battle Shout" } },
        party = { { name = "Chokle", level = 60 } },
        expect = { auraName = "Battle Shout", unit = "party1" },
    },
    {
        name = "Commanding Shout missing on target -> suggested (no minTargetLevel floor set)",
        player = { knownSpellNames = { "Commanding Shout" }, auras = { "Commanding Shout" } },
        target = { name = "Cupa Mortis", level = 1 },
        expect = { auraName = "Commanding Shout", unit = "target" },
    },
    {
        -- Generalization of the blessings "prefer the missing sibling" fix (b7fc2ac):
        -- this isn't blessings-specific logic, it's the shared SelectSpellForGroup
        -- tie-break, so it should behave the same way for any additive typeGroup.
        name = "party member has foreign Battle Shout only -> suggest missing Commanding Shout",
        player = { knownSpellNames = presets.WARRIOR_SHOUTS, auras = { "Battle Shout" } },
        party = {
            { name = "Chokle", level = 60, auras = { { name = "Battle Shout", caster = "other" } } },
        },
        expect = { auraName = "Commanding Shout", unit = "party1" },
    },
}

for _, spellName in ipairs(presets.WARLOCK_ARMOR) do
    cases[#cases + 1] = {
        name = spellName .. ": selfOnly armor suggested for player, not target",
        player = { knownSpellNames = { spellName } },
        target = { name = "Bystander", level = 60 },
        expect = { auraName = spellName, unit = "player" },
    }
end

return cases
