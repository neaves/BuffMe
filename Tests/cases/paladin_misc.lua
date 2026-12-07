-- Seals, Paladin Auras, and Righteous Fury: all `selfOnly = true`, so each must be
-- suggested for "player" and never for a target/party member, even when one is
-- present and totally unbuffed. Each spell is tested in isolation (knownSpellNames
-- with just that one name) to avoid an unspecified same-priority/same-typeGroup tie
-- between siblings that aren't the point of this file (blessings.lua covers tie-break
-- behavior deliberately).
local presets = dofile("Tests/cases/presets.lua")

local SELFONLY_SPELLS = {}
for _, n in ipairs(presets.PALADIN_SEALS) do SELFONLY_SPELLS[#SELFONLY_SPELLS + 1] = n end
for _, n in ipairs(presets.PALADIN_AURAS) do SELFONLY_SPELLS[#SELFONLY_SPELLS + 1] = n end
for _, n in ipairs(presets.PALADIN_RIGHTEOUS_FURY) do SELFONLY_SPELLS[#SELFONLY_SPELLS + 1] = n end

-- Seals are flagged `ineligible = true` in SpellDB.lua (short-duration self-procs,
-- deliberately excluded from auto-suggestion even though they're also selfOnly) --
-- BuffMe_GetKnownBuffSpells filters these out entirely, so they should never surface
-- as a suggestion at all, for anyone.
local INELIGIBLE = {}
for _, n in ipairs(presets.PALADIN_SEALS) do INELIGIBLE[n] = true end

local cases = {}
for _, spellName in ipairs(SELFONLY_SPELLS) do
    if INELIGIBLE[spellName] then
        cases[#cases + 1] = {
            name = spellName .. ": ineligible (short-duration proc) -> never suggested",
            player = { knownSpellNames = { spellName } },
            target = { name = "Bystander", level = 60 },
            expect = nil,
        }
    else
        cases[#cases + 1] = {
            name = spellName .. ": selfOnly spell suggested for player, not target",
            player = { knownSpellNames = { spellName } },
            target = { name = "Bystander", level = 60 },
            expect = { auraName = spellName, unit = "player" },
        }
    end
end

-- selfOnly + already active -> no suggestion at all (not even redirected to target).
cases[#cases + 1] = {
    name = "Devotion Aura already active on player -> no suggestion",
    player = { knownSpellNames = { "Devotion Aura" }, auras = { "Devotion Aura" } },
    target = { name = "Bystander", level = 60 },
    expect = nil,
}

return cases
