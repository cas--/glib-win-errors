# Unified GLib patch management for gvsbuild
# Handles everything: reset, copy to both dirs, register in both classes, verify
# Usage: add-patch-clean.ps1 -patchPath <path-or-name> [-noReset]
#
# Examples:
#   add-patch-clean.ps1 -patchPath 003-fix-socket-reregistration.patch
#   add-patch-clean.ps1 -patchPath C:\Users\Docker\Desktop\Shared\003.patch
#   add-patch-clean.ps1 -patchPath 003 -noReset  # Auto-adds .patch, skips reset

param(
    [Parameter(Mandatory=$true)]
    [string]$patchPath,

    [Parameter(Mandatory=$false)]
    [switch]$noReset = $false
)

# Configuration
$gvsbuildRoot = "C:\gtk-build\github\gvsbuild"
$glibPy = "$gvsbuildRoot\gvsbuild\projects\glib.py"
$patchDirBase = "$gvsbuildRoot\gvsbuild\patches\glib-base"
$patchDirGlib = "$gvsbuildRoot\gvsbuild\patches\glib"
$sharedDir = "C:\Users\Docker\Desktop\Shared"
$sharedPatches = "$sharedDir\patches"

# Normalize patch name
$patchFile = Split-Path $patchPath -Leaf
if ($patchFile -notmatch '\.patch$') {
    $patchFile = "$patchFile.patch"
}

# Find source patch
if (Test-Path $patchPath) {
    $sourcePatch = $patchPath
} elseif (Test-Path "$sharedPatches\$patchFile") {
    $sourcePatch = "$sharedPatches\$patchFile"
} elseif (Test-Path "$sharedDir\$patchPath") {
    $sourcePatch = "$sharedDir\$patchPath"
} elseif (Test-Path "$sharedPatches\$patchPath") {
    $sourcePatch = "$sharedPatches\$patchPath"
} else {
    Write-Host "ERROR: Patch not found" -ForegroundColor Red
    Write-Host "Tried: $patchPath, $sharedPatches\$patchFile, $sharedDir\$patchPath"
    exit 1
}

$patchDestGlibBase = "$patchDirBase\$patchFile"
$patchDestGlib = "$patchDirGlib\$patchFile"

Write-Host "╔═══════════════════════════════════════════════════════╗" -ForegroundColor Cyan
Write-Host "║   GLib Patch Application - gvsbuild                   ║" -ForegroundColor Cyan
Write-Host "╚═══════════════════════════════════════════════════════╝" -ForegroundColor Cyan
Write-Host ""
Write-Host "Patch: " -NoNewline
Write-Host $patchFile -ForegroundColor Yellow
Write-Host "Source: $sourcePatch"
Write-Host ""

# Step 1: Optional reset
if (-not $noReset) {
    Write-Host "[1/5] Resetting to clean state..." -ForegroundColor Cyan
    Push-Location $gvsbuildRoot

    git checkout gvsbuild/projects/glib.py 2>&1 | Out-Null
    git checkout gvsbuild/patches/glib/ 2>&1 | Out-Null
    git checkout gvsbuild/patches/glib-base/ 2>&1 | Out-Null
    git clean -fd gvsbuild/patches/glib/ 2>&1 | Out-Null
    git clean -fd gvsbuild/patches/glib-base/ 2>&1 | Out-Null

    Pop-Location
    Write-Host "      ✓ Reset complete" -ForegroundColor Green
    Write-Host ""
} else {
    Write-Host "[1/5] Skipping reset (use without -noReset to reset)" -ForegroundColor Gray
    Write-Host ""
}

# Step 2: Find the last patch BEFORE copying (to avoid finding our own patch)
Write-Host "[2/5] Finding insertion point..." -ForegroundColor Cyan

$patches = Get-ChildItem $patchDirGlib -Filter "*.patch" |
    Where-Object { $_.Name -match '^\d+' } |
    Sort-Object Name

if ($patches.Count -eq 0) {
    Write-Host "      ERROR: No existing patches found" -ForegroundColor Red
    exit 1
}

$lastPatch = $patches[-1].Name
Write-Host "      Last patch: " -NoNewline
Write-Host $lastPatch -ForegroundColor Yellow
Write-Host "      Will insert: " -NoNewline
Write-Host $patchFile -ForegroundColor Yellow
Write-Host "      ✓ Insertion point found" -ForegroundColor Green
Write-Host ""

# Step 3: Copy patch to both directories
Write-Host "[3/5] Copying patch file..." -ForegroundColor Cyan

Copy-Item $sourcePatch $patchDestGlibBase -Force
Copy-Item $sourcePatch $patchDestGlib -Force

if ((Test-Path $patchDestGlibBase) -and (Test-Path $patchDestGlib)) {
    Write-Host "      ✓ Copied to glib-base/" -ForegroundColor Green
    Write-Host "      ✓ Copied to glib/" -ForegroundColor Green
} else {
    Write-Host "      ERROR: Copy failed" -ForegroundColor Red
    exit 1
}
Write-Host ""

# Step 4: Register in glib.py (add after last patch)
Write-Host "[4/5] Registering in glib.py..." -ForegroundColor Cyan

$content = Get-Content $glibPy -Raw

# Check if already registered
if ($content -match [regex]::Escape($patchFile)) {
    Write-Host "      ⚠ Already registered" -ForegroundColor Yellow
    Write-Host "      Skipping registration" -ForegroundColor Yellow
} else {
    # Add after the last patch in all occurrences (both classes)
    $pattern = [regex]::Escape("`"$lastPatch`",")
    $replacement = "`"$lastPatch`"," + "`n                `"$patchFile`","

    $content = $content -replace $pattern, $replacement
    Set-Content $glibPy $content -NoNewline

    Write-Host "      ✓ Registered after $lastPatch" -ForegroundColor Green
}
Write-Host ""

# Step 5: Verify
Write-Host "[5/5] Verification..." -ForegroundColor Cyan

$errors = @()

# Check files exist
if (-not (Test-Path $patchDestGlibBase)) { $errors += "Missing: glib-base/$patchFile" }
if (-not (Test-Path $patchDestGlib)) { $errors += "Missing: glib/$patchFile" }

# Check registration count
$verify = Get-Content $glibPy -Raw
$count = ([regex]::Matches($verify, [regex]::Escape($patchFile))).Count

Write-Host "      Files in glib-base/: " -NoNewline
Write-Host "✓" -ForegroundColor Green
Write-Host "      Files in glib/: " -NoNewline
Write-Host "✓" -ForegroundColor Green
Write-Host "      Registrations in glib.py: " -NoNewline
Write-Host "$count" -ForegroundColor $(if ($count -eq 2) { "Green" } else { "Yellow" })

if ($count -ne 2) {
    Write-Host "      ⚠ Expected 2 (GLibBase + GLib), found $count" -ForegroundColor Yellow
    $errors += "Registration: expected 2, found $count"
}

Write-Host ""
if ($errors.Count -eq 0) {
    Write-Host "╔═══════════════════════════════════════════════════════╗" -ForegroundColor Green
    Write-Host "║                    SUCCESS ✓                          ║" -ForegroundColor Green
    Write-Host "╚═══════════════════════════════════════════════════════╝" -ForegroundColor Green
    Write-Host ""
    Write-Host "Next: Run rebuild-glib.ps1 to build with the patch" -ForegroundColor Green
    Write-Host ""
    exit 0
} else {
    Write-Host "╔═══════════════════════════════════════════════════════╗" -ForegroundColor Red
    Write-Host "║                    ERRORS FOUND                       ║" -ForegroundColor Red
    Write-Host "╚═══════════════════════════════════════════════════════╝" -ForegroundColor Red
    Write-Host ""
    foreach ($error in $errors) {
        Write-Host "  ✗ $error" -ForegroundColor Red
    }
    Write-Host ""
    exit 1
}
