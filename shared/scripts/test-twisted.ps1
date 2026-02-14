# Twisted GI reactor test suite
#
# Usage:
#   test-twisted.ps1          # Run all tests
#   test-twisted.ps1 -smoke   # Smoke test only
#   test-twisted.ps1 -quick   # Smoke + non-TLS only

param(
    [switch]$smoke = $false,
    [switch]$quick = $false
)

$ErrorActionPreference = "Continue"
$allPassed = $true
$sharedDir = Split-Path $PSScriptRoot -Parent
$twistedDir = Join-Path $sharedDir "twisted-source"

if (-not (Test-Path $twistedDir)) {
    Write-Host "ERROR: Twisted source not found at $twistedDir" -ForegroundColor Red
    exit 1
}

Write-Host "Installing Twisted from source..." -ForegroundColor Yellow
Push-Location $twistedDir
uv pip install --system --quiet -e ".[dev,windows-platform,gtk-platform]"
Pop-Location
Write-Host "[OK] Twisted installed"

# --- Smoke test ---

Write-Host ""
Write-Host "[1/3] Smoke test" -ForegroundColor Cyan

& python -u -c "from twisted.internet import gireactor; r = gireactor.install(); r.callLater(0.1, r.stop); r.run(); print('OK')" 2>&1
if ($LASTEXITCODE -eq 0) {
    Write-Host "      [PASS]" -ForegroundColor Green
} else {
    Write-Host "      [FAIL] exit code $LASTEXITCODE" -ForegroundColor Red
    $allPassed = $false
}

if ($smoke) { exit $(if ($allPassed) { 0 } else { 1 }) }

# --- Non-TLS tests ---

Write-Host ""
Write-Host "[2/3] Non-TLS tests" -ForegroundColor Cyan

Push-Location $twistedDir
& python -m twisted.trial --reactor=gi `
    twisted.internet.test.test_gireactor `
    twisted.internet.test.test_glibbase 2>&1
if ($LASTEXITCODE -eq 0) {
    Write-Host "      [PASS]" -ForegroundColor Green
} else {
    Write-Host "      [FAIL] exit code $LASTEXITCODE" -ForegroundColor Red
    $allPassed = $false
}
Pop-Location

if ($quick) { exit $(if ($allPassed) { 0 } else { 1 }) }

# --- TLS/TCP tests ---

Write-Host ""
Write-Host "[3/3] TLS/TCP tests" -ForegroundColor Cyan

Push-Location $twistedDir
& python -m twisted.trial --reactor=gi `
    twisted.internet.test.test_newtls `
    twisted.internet.test.test_tcp 2>&1
if ($LASTEXITCODE -eq 0) {
    Write-Host "      [PASS]" -ForegroundColor Green
} else {
    Write-Host "      [FAIL] exit code $LASTEXITCODE" -ForegroundColor Red
    $allPassed = $false
}
Pop-Location

# --- Summary ---

Write-Host ""
if ($allPassed) {
    Write-Host "ALL TESTS PASSED" -ForegroundColor Green
} else {
    Write-Host "SOME TESTS FAILED" -ForegroundColor Red
}

exit $(if ($allPassed) { 0 } else { 1 })
