# Comprehensive Twisted GI reactor test suite
# Tests: Smoke test + Non-TLS + TLS/TCP
#
# Usage:
#   test-twisted.ps1          # Run all tests
#   test-twisted.ps1 -smoke   # Smoke test only
#   test-twisted.ps1 -quick   # Smoke + non-TLS only

param(
    [Parameter(Mandatory=$false)]
    [switch]$smoke = $false,

    [Parameter(Mandatory=$false)]
    [switch]$quick = $false
)

$ErrorActionPreference = "Continue"
$startTime = Get-Date

Write-Host "╔═══════════════════════════════════════════════════════╗" -ForegroundColor Cyan
Write-Host "║        Twisted GI Reactor Test Suite                 ║" -ForegroundColor Cyan
Write-Host "╚═══════════════════════════════════════════════════════╝" -ForegroundColor Cyan
Write-Host ""

# Ensure Twisted is installed
$sharedDir = Split-Path $PSScriptRoot -Parent
$twistedDir = Join-Path $sharedDir "twisted-source"

if (-not (Test-Path $twistedDir)) {
    Write-Host "ERROR: Twisted source not found at $twistedDir" -ForegroundColor Red
    exit 1
}

Write-Host "Installing Twisted from source..." -ForegroundColor Yellow
Push-Location $twistedDir
python -m pip install --quiet -e .[dev,windows-platform,gtk-platform]
Pop-Location
Write-Host "✓ Twisted installed" -ForegroundColor Green
Write-Host ""

$allPassed = $true

# ═══════════════════════════════════════════════════════════════════════
# Test 1: Smoke Test (Basic reactor functionality)
# ═══════════════════════════════════════════════════════════════════════

Write-Host "[1/3] Smoke Test: Reactor install and run" -ForegroundColor Cyan
Write-Host "      Testing basic reactor functionality..." -ForegroundColor Gray

$smokeCode = @"
import sys
from twisted.internet import gireactor

sys.stdout.write("Installing reactor...\n")
sys.stdout.flush()
reactor = gireactor.install()

sys.stdout.write("Starting reactor with callLater...\n")
sys.stdout.flush()
reactor.callLater(0.1, reactor.stop)

sys.stdout.write("Running reactor...\n")
sys.stdout.flush()
reactor.run()

sys.stdout.write("SUCCESS: Reactor stopped cleanly\n")
sys.stdout.flush()
"@

$proc = Start-Process python -ArgumentList "-u","-c",$smokeCode `
    -RedirectStandardOutput smoke_out.txt `
    -RedirectStandardError smoke_err.txt `
    -NoNewWindow -PassThru -Wait

$smokeOut = Get-Content smoke_out.txt -Raw -ErrorAction SilentlyContinue
$smokeErr = Get-Content smoke_err.txt -Raw -ErrorAction SilentlyContinue

if ($proc.ExitCode -eq 0 -and $smokeOut -match "SUCCESS") {
    Write-Host "      ✓ Smoke test passed" -ForegroundColor Green
} else {
    Write-Host "      ✗ Smoke test failed (exit: $($proc.ExitCode))" -ForegroundColor Red
    if ($smokeErr) {
        Write-Host "      Error: $smokeErr" -ForegroundColor Red
    }
    $allPassed = $false
}
Write-Host ""

if ($smoke) {
    Write-Host "Smoke test only - skipping comprehensive tests" -ForegroundColor Yellow
    exit $(if ($allPassed) { 0 } else { 1 })
}

# ═══════════════════════════════════════════════════════════════════════
# Test 2: Non-TLS Tests
# ═══════════════════════════════════════════════════════════════════════

Write-Host "[2/3] Non-TLS Tests: GI reactor and GLib base" -ForegroundColor Cyan
Write-Host "      Running: twisted.internet.test.test_gireactor" -ForegroundColor Gray
Write-Host "               twisted.internet.test.test_glibbase" -ForegroundColor Gray

Push-Location $twistedDir

$proc = Start-Process python -ArgumentList "-m","twisted.trial","--reactor=gi", `
    "twisted.internet.test.test_gireactor", `
    "twisted.internet.test.test_glibbase" `
    -RedirectStandardOutput nontls_out.txt `
    -RedirectStandardError nontls_err.txt `
    -NoNewWindow -PassThru -Wait

Pop-Location

$nonTlsOut = Get-Content nontls_out.txt -Raw -ErrorAction SilentlyContinue
$nonTlsErr = Get-Content nontls_err.txt -Raw -ErrorAction SilentlyContinue

# Parse results
if ($nonTlsOut -match "PASSED \(successes=(\d+)\)") {
    $passed = $matches[1]
    Write-Host "      ✓ Non-TLS tests passed ($passed successes)" -ForegroundColor Green
} elseif ($nonTlsOut -match "FAILED") {
    Write-Host "      ✗ Non-TLS tests failed" -ForegroundColor Red
    if ($nonTlsErr) {
        Write-Host "      Error summary: $(($nonTlsErr -split "`n" | Select-Object -First 3) -join ' ')" -ForegroundColor Red
    }
    $allPassed = $false
} else {
    Write-Host "      ⚠ Non-TLS tests: Unable to parse results" -ForegroundColor Yellow
    Write-Host "      Exit code: $($proc.ExitCode)" -ForegroundColor Gray
    if ($proc.ExitCode -ne 0) {
        $allPassed = $false
    }
}
Write-Host ""

if ($quick) {
    Write-Host "Quick mode - skipping TLS tests" -ForegroundColor Yellow
    $endTime = Get-Date
    $duration = $endTime - $startTime
    Write-Host ""
    Write-Host "Duration: $($duration.ToString('mm\:ss'))" -ForegroundColor Gray
    exit $(if ($allPassed) { 0 } else { 1 })
}

# ═══════════════════════════════════════════════════════════════════════
# Test 3: TLS/TCP Tests
# ═══════════════════════════════════════════════════════════════════════

Write-Host "[3/3] TLS/TCP Tests: Advanced networking" -ForegroundColor Cyan
Write-Host "      Running: twisted.internet.test.test_newtls" -ForegroundColor Gray
Write-Host "               twisted.internet.test.test_tcp" -ForegroundColor Gray

Push-Location $twistedDir

$proc = Start-Process python -ArgumentList "-m","twisted.trial","--reactor=gi", `
    "twisted.internet.test.test_newtls", `
    "twisted.internet.test.test_tcp" `
    -RedirectStandardOutput tls_out.txt `
    -RedirectStandardError tls_err.txt `
    -NoNewWindow -PassThru -Wait

Pop-Location

$tlsOut = Get-Content tls_out.txt -Raw -ErrorAction SilentlyContinue
$tlsErr = Get-Content tls_err.txt -Raw -ErrorAction SilentlyContinue

# Parse results
if ($tlsOut -match "PASSED \(successes=(\d+)\)") {
    $passed = $matches[1]
    Write-Host "      ✓ TLS/TCP tests passed ($passed successes)" -ForegroundColor Green
} elseif ($tlsOut -match "FAILED") {
    Write-Host "      ✗ TLS/TCP tests failed" -ForegroundColor Red
    if ($tlsErr) {
        Write-Host "      Error summary: $(($tlsErr -split "`n" | Select-Object -First 3) -join ' ')" -ForegroundColor Red
    }
    $allPassed = $false
} else {
    Write-Host "      ⚠ TLS/TCP tests: Unable to parse results" -ForegroundColor Yellow
    Write-Host "      Exit code: $($proc.ExitCode)" -ForegroundColor Gray
    if ($proc.ExitCode -ne 0) {
        $allPassed = $false
    }
}

# ═══════════════════════════════════════════════════════════════════════
# Summary
# ═══════════════════════════════════════════════════════════════════════

$endTime = Get-Date
$duration = $endTime - $startTime

Write-Host ""
Write-Host "╔═══════════════════════════════════════════════════════╗" -ForegroundColor $(if ($allPassed) { "Green" } else { "Red" })
Write-Host "║                    $(if ($allPassed) { "ALL TESTS PASSED ✓" } else { "SOME TESTS FAILED ✗" })                 ║" -ForegroundColor $(if ($allPassed) { "Green" } else { "Red" })
Write-Host "╚═══════════════════════════════════════════════════════╝" -ForegroundColor $(if ($allPassed) { "Green" } else { "Red" })
Write-Host ""
Write-Host "Duration: $($duration.ToString('mm\:ss'))" -ForegroundColor Gray
Write-Host ""

# Output file locations
Write-Host "Output files:" -ForegroundColor Gray
Write-Host "  Smoke:   smoke_out.txt, smoke_err.txt" -ForegroundColor Gray
Write-Host "  Non-TLS: nontls_out.txt, nontls_err.txt" -ForegroundColor Gray
Write-Host "  TLS/TCP: tls_out.txt, tls_err.txt" -ForegroundColor Gray
Write-Host ""

exit $(if ($allPassed) { 0 } else { 1 })
