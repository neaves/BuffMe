-- Cross-cutting BuffMe_GetNextCast() mechanics that aren't tied to any one class:
-- combat excludes "target", global-singleton typeGroup coverage, targetGroup and
-- playerGroup conflict skips, out-of-range skip, and the "nothing to do" cases.
return {
    {
        name = "in combat: friendly target is excluded from candidacy entirely",
        player = { knownSpellNames = { "Blessing of Might", "Blessing of Wisdom", "Blessing of Kings" },
                   auras = { "Blessing of Might" } },
        target = { name = "Cupa Mortis", level = 60 },
        inCombat = true,
        expect = nil,
    },
    {
        name = "global-singleton typeGroup covered on one unit skips suggestion for everyone",
        player = { knownSpellNames = { "Blessing of Might", "Blessing of Wisdom", "Blessing of Kings" } },
        party = {
            { name = "Chokle", level = 60, auras = { { name = "Blessing of Kings", caster = "other" } } },
            { name = "Ester",  level = 60 },
        },
        globalTypeGroups = { blessings = true },
        expect = nil,
    },
    {
        -- Thorns and Commanding Shout are deliberately paired into a shared
        -- targetGroup purely to exercise the mechanism (not a real game relationship)
        -- -- see GetNextCast's "already has a same-or-higher priority targetGroup
        -- sibling" skip in optimizer.lua.
        name = "targetGroup conflict: recipient already has a same-group sibling from us",
        player = {
            knownSpellNames = { "Thorns", "Commanding Shout" },
            auras = { "Commanding Shout" },
        },
        target = {
            name = "Cupa Mortis", level = 60,
            auras = { { name = "Thorns", caster = "player" } },
        },
        spellToTargetGroup = { [467] = "pair", [469] = "pair" },
        targetGroupMembers = { pair = { 467, 469 } },
        expect = nil,
    },
    {
        -- Thorns and Commanding Shout paired into a shared playerGroup purely to
        -- exercise the mechanism -- see GetNextCast's "our playerGroup is already
        -- active on the caster" skip in optimizer.lua.
        name = "playerGroup conflict: caster's own active buff blocks a sibling spell for anyone",
        player = {
            knownSpellNames = { "Thorns", "Commanding Shout" },
            auras = { "Thorns" },
        },
        party = { { name = "Chokle", level = 60 } },
        spellToPlayerGroup = { [467] = "testpg", [469] = "testpg" },
        expect = nil,
    },
    {
        name = "out-of-range target is the only candidate -> no suggestion",
        player = { knownSpellNames = { "Blessing of Might", "Blessing of Wisdom", "Blessing of Kings" },
                   auras = { "Blessing of Might" } },
        target = { name = "Cupa Mortis", level = 60 },
        outOfRange = { "target" },
        expect = nil,
    },
    {
        name = "nothing to do: no party, no target, player fully covered",
        player = {
            knownSpellNames = { "Blessing of Might", "Blessing of Wisdom", "Blessing of Kings" },
            auras = { "Blessing of Might", "Blessing of Wisdom", "Blessing of Kings" },
        },
        expect = nil,
    },
    {
        name = "fully-buffed party -> no suggestion",
        player = {
            knownSpellNames = { "Blessing of Might", "Blessing of Wisdom", "Blessing of Kings" },
            auras = { "Blessing of Might", "Blessing of Wisdom", "Blessing of Kings" },
        },
        party = {
            { name = "Chokle", level = 60, auras = { { name = "Blessing of Kings", caster = "player" } } },
            { name = "Ester",  level = 60, auras = { { name = "Blessing of Kings", caster = "player" } } },
        },
        expect = nil,
    },
}
