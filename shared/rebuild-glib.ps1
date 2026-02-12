# Rebuild GLib with patches from shared/glib-source/
#
# Uses gvsbuild with --clean-built --fast-build to skip unchanged dependencies.
# Our patch (003-fix-socket-reregistration.patch) is registered in gvsbuild's
# glib-base project config and applied automatically during the build.
#
# Prerequisites:
#   - Patch file at: C:\gtk-build\github\gvsbuild\gvsbuild\patches\glib-base\003-fix-socket-reregistration.patch
#   - Patch registered in: C:\gtk-build\github\gvsbuild\gvsbuild\projects\glib.py (GLibBase class)

$startTime = Get-Date
Write-Host "=== Rebuilding GLib ===" -ForegroundColor Green
Write-Host "Started at: $startTime`n" -ForegroundColor Gray

Set-Location C:\gtk-build\github\gvsbuild

# --clean-built: only re-extract glib-base and glib (not all deps)
# --fast-build:  skip deps that haven't changed (ninja, meson, zlib, etc.)
Write-Host "Running: uv run gvsbuild build --clean-built --fast-build glib-base glib" -ForegroundColor Yellow
uv run gvsbuild build --clean-built --fast-build glib-base glib

if ($LASTEXITCODE -ne 0) {
    Write-Host "`nERROR: Build failed" -ForegroundColor Red
    exit 1
}

$endTime = Get-Date
$duration = $endTime - $startTime
Write-Host "`n=== Rebuild Complete ===" -ForegroundColor Green
Write-Host "Duration: $($duration.ToString('mm\:ss'))" -ForegroundColor Gray
