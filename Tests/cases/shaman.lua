-- Shaman: Stoneskin Totem -- the first curated totem (2026-12-08, live-harvested from
-- a level-4 Shaman). `groupCast = true` models "always casts on yourself" (a totem
-- has no real target); `partyOnly = true` keeps a freestanding "target" out of
-- consideration entirely. The aura it actually grants is named "Stoneskin", not
-- "Stoneskin Totem" -- see the SpellDB.lua entry's own comment.
return {
    {
        name = "Stoneskin Totem known, party member missing it -> cast on player (groupCast)",
        player = { knownSpellNames = { "Stoneskin Totem" } },
        party = { { name = "Columnar", level = 1 } },
        expect = { auraName = "Stoneskin", unit = "player" },
    },
    {
        -- Both player and Columnar already have the totem's aura (attributed to the
        -- caster, per the 2026-12-08 harvest -- see the SpellDB.lua entry's comment)
        -- -- nobody has an actual gap, so nothing should be suggested. (If ONLY the
        -- player had it, Columnar would still correctly get offered a recast --
        -- that's not tested here since it's the same "additive per unit" behavior
        -- blessings.lua already covers, not something totem-specific.)
        name = "Stoneskin Totem already covering everyone -> no suggestion",
        player = { knownSpellNames = { "Stoneskin Totem" }, auras = { "Stoneskin" } },
        party = { { name = "Columnar", level = 1, auras = { { name = "Stoneskin", caster = "player" } } } },
        expect = nil,
    },
    {
        -- partyOnly: with the player's own totem already up and no real party member
        -- around, an unbuffed friendly TARGET must not trigger a (meaningless, since
        -- a totem can't actually be aimed at anyone) "recast" suggestion.
        name = "partyOnly: player already covered, lone target is not a valid candidate",
        player = { knownSpellNames = { "Stoneskin Totem" }, auras = { "Stoneskin" } },
        target = { name = "Bystander", level = 60 },
        expect = nil,
    },
}
