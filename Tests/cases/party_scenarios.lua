-- Integration-style scenarios closer to the original ask: a realistic full party (1-5
-- units including the player), mixed buff states, asserting the single next
-- suggestion GetNextCast should produce.
local presets = dofile("Tests/cases/presets.lua")

return {
    {
        -- Chokle is totally unbuffed, so both Might and Kings are equally "absent" for
        -- him -- same as the plain unbuffed-target baseline in blessings.lua, the
        -- static rank tie-break (Kings > Wisdom > Might) decides it, not presence.
        name = "3-member party, mixed needs -> first in-range gap wins (Chokle, Kings)",
        player = { knownSpellNames = presets.PALADIN_BLESSINGS, auras = { "Blessing of Kings" } },
        party = {
            { name = "Chokle",  level = 60, powerType = "other" },
            { name = "Ester",   level = 60, powerType = "mana",
              auras = { { name = "Blessing of Kings", caster = "other" } } },
            { name = "Renault", level = 60, powerType = "mana" },
        },
        expect = { auraName = "Blessing of Kings", unit = "party1" },
    },
    {
        name = "same party, Chokle out of range -> Ester's missing Wisdom wins instead",
        player = { knownSpellNames = presets.PALADIN_BLESSINGS, auras = { "Blessing of Kings" } },
        party = {
            { name = "Chokle",  level = 60, powerType = "other" },
            { name = "Ester",   level = 60, powerType = "mana",
              auras = { { name = "Blessing of Kings", caster = "other" } } },
            { name = "Renault", level = 60, powerType = "mana" },
        },
        outOfRange = { "party1" },
        expect = { auraName = "Blessing of Wisdom", unit = "party2" },
    },
    {
        name = "same party, Chokle and Ester both out of range -> Renault's Kings wins",
        player = { knownSpellNames = presets.PALADIN_BLESSINGS, auras = { "Blessing of Kings" } },
        party = {
            { name = "Chokle",  level = 60, powerType = "other" },
            { name = "Ester",   level = 60, powerType = "mana",
              auras = { { name = "Blessing of Kings", caster = "other" } } },
            { name = "Renault", level = 60, powerType = "mana" },
        },
        outOfRange = { "party1", "party2" },
        expect = { auraName = "Blessing of Kings", unit = "party3" },
    },
    {
        name = "full 4-member party all out of range -> falls through to the friendly target",
        player = { knownSpellNames = presets.PALADIN_BLESSINGS, auras = { "Blessing of Kings" } },
        party = {
            { name = "Chokle",  level = 60 },
            { name = "Ester",   level = 60 },
            { name = "Renault", level = 60 },
            { name = "Autumn",  level = 60 },
        },
        target = { name = "Cupa Mortis", level = 60 },
        outOfRange = { "party1", "party2", "party3", "party4" },
        expect = { auraName = "Blessing of Kings", unit = "target" },
    },
    {
        name = "every party member already covered by the player -> the player's own gap wins",
        player = { knownSpellNames = presets.PALADIN_BLESSINGS },
        party = {
            { name = "Chokle", level = 60,
              auras = {
                  { name = "Blessing of Might",  caster = "player" },
                  { name = "Blessing of Wisdom", caster = "player" },
                  { name = "Blessing of Kings",  caster = "player" },
              } },
            { name = "Ester", level = 60,
              auras = {
                  { name = "Blessing of Might",  caster = "player" },
                  { name = "Blessing of Wisdom", caster = "player" },
                  { name = "Blessing of Kings",  caster = "player" },
              } },
        },
        expect = { auraName = "Blessing of Kings", unit = "player" },
    },
}
