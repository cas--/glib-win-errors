# Create symbolic link from shared folder to GLib source
# This allows editing GLib source files from the Linux host

Write-Host "=== Creating GLib Source Symbolic Link ===" -ForegroundColor Green

$glibSource = "C:\gtk-build\build\x64\release\glib\glib"
$linkPath = "C:\Users\Docker\Desktop\Shared\glib-source"

if (-not (Test-Path $glibSource)) {
    Write-Host "ERROR: GLib source not found at $glibSource" -ForegroundColor Red
    Write-Host "Make sure the build has completed first." -ForegroundColor Yellow
    exit 1
}

if (Test-Path $linkPath) {
    # Check if it's already a valid link
    $item = Get-Item $linkPath -Force
    if ($item.Attributes -match "ReparsePoint") {
        Write-Host "Directory junction already exists: $linkPath" -ForegroundColor Gray
        Write-Host "Target: $($item.Target)" -ForegroundColor Gray
    } else {
        Write-Host "ERROR: $linkPath exists but is not a junction/link" -ForegroundColor Red
        Write-Host "Remove it manually and run this script again." -ForegroundColor Yellow
        exit 1
    }
} else {
    Write-Host "Creating directory junction (no admin required)..." -ForegroundColor Yellow
    # Use cmd mklink /J for directory junction (doesn't require admin)
    cmd /c mklink /J "$linkPath" "$glibSource" | Out-Null
    if ($LASTEXITCODE -eq 0) {
        Write-Host "Created: $linkPath -> $glibSource" -ForegroundColor Green
    } else {
        Write-Host "ERROR: Failed to create directory junction" -ForegroundColor Red
        exit 1
    }
}

Write-Host "`nYou can now edit GLib source files from Linux at:" -ForegroundColor Cyan
Write-Host "  ./shared/glib-source/giowin32.c" -ForegroundColor Cyan
Write-Host "  ./shared/glib-source/gmain.c" -ForegroundColor Cyan
