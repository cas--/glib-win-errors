# GLib Windows Socket Bug Investigation - Environment Setup
# Run this in administrator PowerShell after Windows is installed
#
# This installs:
# - Python 3.13
# - Visual Studio 2022 Build Tools (C/C++ compiler)
# - MSYS2 (Unix tools needed by gvsbuild)
# - Git
# - uv (Python package manager)
# - gvsbuild (builds GTK/GLib stack from source)

$startTime = Get-Date
Write-Host "=== GLib Windows Socket Bug - Environment Setup ===" -ForegroundColor Green
Write-Host "Started at: $startTime`n" -ForegroundColor Gray

# Step 1: Install prerequisites via winget
$stepTime = Get-Date
Write-Host "`nStep 1: Installing prerequisites... [$stepTime]" -ForegroundColor Yellow

winget install --id Python.Python.3.13 -e --source winget
winget install --id Git.Git -e --source winget --accept-source-agreements --accept-package-agreements
winget install --id MSYS2.MSYS2 -e --source winget
winget install Microsoft.VisualStudio.2022.BuildTools -e --source winget --silent --override "--wait --quiet --add ProductLang En-us --add Microsoft.VisualStudio.Workload.VCTools --includeRecommended"
winget install --id=astral-sh.uv -e

# Refresh PATH
$env:Path = [System.Environment]::GetEnvironmentVariable("Path","Machine") + ";" + [System.Environment]::GetEnvironmentVariable("Path","User")

# Step 2: Clone and set up gvsbuild
$stepTime = Get-Date
Write-Host "`nStep 2: Setting up gvsbuild... [$stepTime]" -ForegroundColor Yellow

mkdir C:\gtk-build\github -Force | Out-Null
cd C:\gtk-build\github

if (-not (Test-Path "gvsbuild")) {
    git clone https://github.com/wingtk/gvsbuild.git
}
cd gvsbuild
uv sync --no-dev

# Step 3: Build GTK3 stack with PyGObject support
$stepTime = Get-Date
Write-Host "`nStep 3: Building GTK3 + PyGObject (this takes a while)... [$stepTime]" -ForegroundColor Yellow
Write-Host "This builds GLib, GTK3, PyGObject and all dependencies from source."

uv run gvsbuild build --enable-gi --py-wheel gtk3 pygobject

# Step 4: Set environment
$stepTime = Get-Date
Write-Host "`nStep 4: Setting environment variables... [$stepTime]" -ForegroundColor Yellow

$gtkBin = "C:\gtk-build\gtk\x64\release\bin"
[System.Environment]::SetEnvironmentVariable("Path", "$gtkBin;" + [System.Environment]::GetEnvironmentVariable("Path", "User"), "User")
$env:Path = "$gtkBin;" + $env:Path

# Step 5: Verify
$stepTime = Get-Date
Write-Host "`nStep 5: Verifying installation... [$stepTime]" -ForegroundColor Yellow

python -c "import gi; gi.require_version('GLib', '2.0'); from gi.repository import GLib; print(f'GLib version: {GLib.MAJOR_VERSION}.{GLib.MINOR_VERSION}.{GLib.MICRO_VERSION}')"

$endTime = Get-Date
$duration = $endTime - $startTime
Write-Host "`n=== Setup Complete ===" -ForegroundColor Green
Write-Host "Started:  $startTime" -ForegroundColor Gray
Write-Host "Finished: $endTime" -ForegroundColor Gray
Write-Host "Duration: $($duration.ToString('hh\:mm\:ss'))" -ForegroundColor Gray
Write-Host "Run the test with:"
Write-Host "  python Z:\shared\test_glib_socket_bug.py" -ForegroundColor Cyan
Write-Host "`nTo rebuild GLib after making changes:"
Write-Host "  cd C:\gtk-build\github\gvsbuild"
Write-Host "  uv run gvsbuild build --clean glib" -ForegroundColor Cyan
