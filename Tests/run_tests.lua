-- BuffMe suggestion-engine test runner. Run from the BuffMe addon folder:
--   lua.exe Tests\run_tests.lua
-- (or via Tools\Run-Tests.ps1). Requires a Lua 5.x interpreter -- see the Tests plan
-- (abundant-fluttering-patterson.md) for why a plain Lua interpreter is enough: these
-- two files are clean, modern Lua with no client-specific syntax, only a WoW API
-- surface that Tests\wow_mock.lua mocks.
--
-- Loads the REAL SpellDB.lua + optimizer.lua (the actual code under test) against the
-- mock WoW API + fixture builder, then runs every declarative case in Tests\cases\.

dofile("Tests/wow_mock.lua")
dofile("SpellDB.lua")     -- defines the real, global BuffMe_OfficialDB
dofile("optimizer.lua")   -- defines the real BuffMe_GetNextCast() under test
dofile("Tests/fixture.lua")

-- Case files to run, in display order. Add new files here as they're created.
local CASE_FILES = {
    "blessings",
    "paladin_misc",
    "warrior_warlock",
    "priest",
    "mage",
    "druid",
    "shaman",
    "engine_mechanics",
    "party_scenarios",
}

local totalPass, totalFail = 0, 0
local failures = {}

for _, fileName in ipairs(CASE_FILES) do
    local path = "Tests/cases/" .. fileName .. ".lua"
    local chunk, loadErr = loadfile(path)
    if not chunk then
        error("failed to load " .. path .. ": " .. tostring(loadErr))
    end
    local cases = chunk()
    print(string.format("== %s (%d case%s) ==", fileName, #cases, #cases == 1 and "" or "s"))

    for _, case in ipairs(cases) do
        local ok, spellId, unit = pcall(function()
            Fixture.Apply(case)
            return BuffMe_GetNextCast()
        end)

        if not ok then
            totalFail = totalFail + 1
            local msg = string.format("[%s] %s -- ERROR: %s", fileName, case.name, tostring(spellId))
            print("  FAIL " .. case.name .. "  (error -- see summary)")
            failures[#failures + 1] = msg
        else
            local pass, reason = Fixture.Check(case.expect, spellId, unit)
            if pass then
                totalPass = totalPass + 1
                print("  pass " .. case.name)
            else
                totalFail = totalFail + 1
                print("  FAIL " .. case.name .. "  (" .. reason .. ")")
                failures[#failures + 1] = string.format("[%s] %s -- %s", fileName, case.name, reason)
            end
        end
    end
end

print("")
print(string.format("%d passed, %d failed, %d total", totalPass, totalFail, totalPass + totalFail))

if #failures > 0 then
    print("")
    print("Failures:")
    for _, f in ipairs(failures) do
        print("  - " .. f)
    end
    os.exit(1)
end
