# Rebuild GLib after making source changes
# Edit: C:\gtk-build\build\x64\release\glib-2.86.3\glib\giowin32.c
# Then run this script to rebuild

$startTime = Get-Date
Write-Host "=== Rebuilding GLib ===" -ForegroundColor Green
Write-Host "Started at: $startTime`n" -ForegroundColor Gray

# Ensure we're in the gvsbuild directory
Set-Location C:\gtk-build\github\gvsbuild

# Rebuild GLib
Write-Host "Running: uv run gvsbuild build --clean glib" -ForegroundColor Yellow
uv run gvsbuild build --clean glib

$endTime = Get-Date
$duration = $endTime - $startTime
Write-Host "`n=== Rebuild Complete ===" -ForegroundColor Green
Write-Host "Duration: $($duration.ToString('mm\:ss'))" -ForegroundColor Gray
Write-Host "`nRun tests with:" -ForegroundColor Yellow
Write-Host "  .\test-bug.ps1" -ForegroundColor Cyan
