# Sync GLib source files to/from shared folder
# This allows editing from Linux when junction/symlink isn't supported

param(
    [Parameter(Mandatory=$false)]
    [ValidateSet("to-shared", "from-shared")]
    [string]$Direction = "to-shared"
)

$glibSourceDir = "C:\gtk-build\build\x64\release\glib\glib"
$sharedGlibDir = "C:\Users\Docker\Desktop\Shared\glib-source"

if (-not (Test-Path $glibSourceDir)) {
    Write-Host "ERROR: GLib source not found at $glibSourceDir" -ForegroundColor Red
    exit 1
}

if ($Direction -eq "to-shared") {
    Write-Host "=== Copying GLib source TO shared folder ===" -ForegroundColor Green

    # Copy glib source files to shared
    if (Test-Path $sharedGlibDir) {
        Remove-Item $sharedGlibDir -Recurse -Force
    }

    Copy-Item $glibSourceDir $sharedGlibDir -Recurse
    Write-Host "Copied: $glibSourceDir -> $sharedGlibDir" -ForegroundColor Cyan
    Write-Host "`nYou can now edit files in ./shared/glib-source/ from Linux" -ForegroundColor Yellow
    Write-Host "After editing, run: .\sync-glib-source.ps1 -Direction from-shared" -ForegroundColor Yellow

} elseif ($Direction -eq "from-shared") {
    Write-Host "=== Copying GLib source FROM shared folder ===" -ForegroundColor Green

    if (-not (Test-Path $sharedGlibDir)) {
        Write-Host "ERROR: No source in shared folder at $sharedGlibDir" -ForegroundColor Red
        exit 1
    }

    # Copy modified files back
    Copy-Item "$sharedGlibDir\*" $glibSourceDir -Recurse -Force
    Write-Host "Copied: $sharedGlibDir -> $glibSourceDir" -ForegroundColor Cyan
    Write-Host "`nSource files updated. Now rebuild GLib with:" -ForegroundColor Yellow
    Write-Host "  .\rebuild-glib.ps1" -ForegroundColor Cyan
}

Write-Host "`n=== Sync Complete ===" -ForegroundColor Green
