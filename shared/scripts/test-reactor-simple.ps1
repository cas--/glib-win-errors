$ErrorActionPreference = "Continue"

Write-Host "Testing Twisted GI reactor with patched GLib..."
Write-Host ""

$code = @"
import sys
sys.stdout.write("Step 1: Importing...\n")
sys.stdout.flush()

from twisted.internet import gireactor
sys.stdout.write("Step 2: Installing reactor...\n")
sys.stdout.flush()

reactor = gireactor.install()
sys.stdout.write("Step 3: Reactor installed\n")
sys.stdout.flush()

reactor.callLater(0.1, reactor.stop)
sys.stdout.write("Step 4: Starting reactor...\n")
sys.stdout.flush()

reactor.run()
sys.stdout.write("Step 5: Reactor stopped!\n")
sys.stdout.flush()
"@

$proc = Start-Process python -ArgumentList "-u","-c",$code `
    -RedirectStandardOutput test_react_out.txt `
    -RedirectStandardError test_react_err.txt `
    -NoNewWindow -PassThru

for ($i = 0; $i -lt 15; $i++) {
    if ($proc.HasExited) {
        Write-Host "Process exited after $i seconds"
        break
    }
    Start-Sleep -Seconds 1
    if (Test-Path test_react_out.txt) {
        $content = Get-Content test_react_out.txt -Raw -ErrorAction SilentlyContinue
        if ($content) {
            Write-Host "Output so far:"
            Write-Host $content
        }
    }
}

if (-not $proc.HasExited) {
    Write-Host "Process still running after 15s - killing it"
    $proc | Stop-Process -Force
    Start-Sleep -Seconds 1
}

Write-Host ""
Write-Host "=== STDOUT ==="
if (Test-Path test_react_out.txt) { Get-Content test_react_out.txt -ErrorAction SilentlyContinue }

Write-Host ""
Write-Host "=== STDERR ==="
if (Test-Path test_react_err.txt) { Get-Content test_react_err.txt -ErrorAction SilentlyContinue }

Write-Host ""
Write-Host "Exit code: $($proc.ExitCode)"
