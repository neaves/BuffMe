# Run BuffMe's out-of-game suggestion-engine test suite (Tests\run_tests.lua).
#
# Usage: .\Run-Tests.ps1
#
# Exits non-zero if any case fails (matches run_tests.lua's own os.exit(1)).

$AddonRoot = Split-Path -Parent $PSScriptRoot

Push-Location $AddonRoot
try {
    lua Tests\run_tests.lua
    exit $LASTEXITCODE
}
finally {
    Pop-Location
}
