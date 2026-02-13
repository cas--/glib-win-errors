$ErrorActionPreference = "Continue"
cd C:\Users\Docker\Desktop\Shared\twisted-source

Write-Host "Starting Twisted trial tests with GI reactor..."
Write-Host ""

$proc = Start-Process python -ArgumentList "-m","twisted.trial","--reactor=gi","twisted.internet.test.test_glibbase" `
    -RedirectStandardOutput test_out.txt `
    -RedirectStandardError test_err.txt `
    -NoNewWindow -PassThru

# Wait max 15 seconds
$waited = $false
for ($i = 0; $i -lt 15; $i++) {
    if ($proc.HasExited) {
        Write-Host "Test completed in $i seconds"
        $waited = $true
        break
    }
    Start-Sleep -Seconds 1
}

if (-not $waited) {
    Write-Host "Test did not complete in 15 seconds - killing process"
    $proc | Stop-Process -Force
}

Write-Host ""
Write-Host "=== STDOUT ==="
if (Test-Path test_out.txt) { Get-Content test_out.txt }

Write-Host ""
Write-Host "=== STDERR ==="
if (Test-Path test_err.txt) { Get-Content test_err.txt }

Write-Host ""
Write-Host "Exit code: $($proc.ExitCode)"
