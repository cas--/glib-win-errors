# Unified GLib patch management for gvsbuild
# Generates patch from git diff OR applies existing patch
# Handles: generate, copy to both dirs, register in both classes, verify
#
# Usage:
#   apply-glib-patch.ps1 -source glib-source      # Generate from git diff
#   apply-glib-patch.ps1 -patch 003               # Use existing patch
#   apply-glib-patch.ps1 -patch 003.patch         # Use existing patch
#   apply-glib-patch.ps1 -source glib-source -name 003-debug  # Custom name

param(
    [Parameter(Mandatory=$false)]
    [string]$source,

    [Parameter(Mandatory=$false)]
    [string]$patch,

    [Parameter(Mandatory=$false)]
    [string]$name = "003-fix-socket-reregistration",

    [Parameter(Mandatory=$false)]
    [switch]$noReset = $false
)

# Configuration
$gvsbuildRoot = "C:\gtk-build\github\gvsbuild"
$glibPy = "$gvsbuildRoot\gvsbuild\projects\glib.py"
$patchDirBase = "$gvsbuildRoot\gvsbuild\patches\glib-base"
$patchDirGlib = "$gvsbuildRoot\gvsbuild\patches\glib"
$sharedDir = "C:\Users\Docker\Desktop\Shared"

# Validate parameters
if (-not $source -and -not $patch) {
    Write-Host "ERROR: Must specify either -source or -patch" -ForegroundColor Red
    Write-Host ""
    Write-Host "Usage:"
    Write-Host "  apply-glib-patch.ps1 -source glib-source        # Generate from git diff"
    Write-Host "  apply-glib-patch.ps1 -patch 003                 # Use existing patch"
    Write-Host "  apply-glib-patch.ps1 -patch 003.patch           # Use existing patch"
    Write-Host "  apply-glib-patch.ps1 -source glib-source -name 003-debug"
    exit 1
}

if ($source -and $patch) {
    Write-Host "ERROR: Cannot specify both -source and -patch" -ForegroundColor Red
    exit 1
}

Write-Host "=======================================================" -ForegroundColor Cyan
Write-Host "   GLib Patch Application - gvsbuild                   " -ForegroundColor Cyan
Write-Host "=======================================================" -ForegroundColor Cyan
Write-Host ""

# Determine patch file and source
if ($source) {
    # Generate mode
    $glibSourceDir = Join-Path $sharedDir $source

    if (-not (Test-Path $glibSourceDir)) {
        Write-Host "ERROR: Source directory not found: $glibSourceDir" -ForegroundColor Red
        exit 1
    }

    # Normalize patch name
    $patchFile = $name
    if ($patchFile -notmatch '\.patch$') {
        $patchFile = "$patchFile.patch"
    }

    Write-Host "Mode: " -NoNewline
    Write-Host "Generate from git diff" -ForegroundColor Yellow
    Write-Host "Source: $glibSourceDir"
    Write-Host "Output: $patchFile"
    Write-Host ""

    # Generate patch from git diff
    Write-Host "[1/6] Generating patch from git diff..." -ForegroundColor Cyan
    Push-Location $glibSourceDir

    $patchContent = git diff glib/giowin32.c 2>&1
    if ($LASTEXITCODE -ne 0) {
        Write-Host "      ERROR: git diff failed" -ForegroundColor Red
        Pop-Location
        exit 1
    }

    if ([string]::IsNullOrWhiteSpace($patchContent)) {
        Write-Host "      ERROR: No changes detected in glib/giowin32.c" -ForegroundColor Red
        Write-Host "      Edit the file first: $glibSourceDir\glib\giowin32.c" -ForegroundColor Yellow
        Pop-Location
        exit 1
    }

    # Save patch to shared/patches/
    $patchesDir = Join-Path (Split-Path $glibSourceDir -Parent) "patches"
    New-Item -ItemType Directory -Force -Path $patchesDir | Out-Null
    $sourcePatch = Join-Path $patchesDir $patchFile

    Set-Content -Path $sourcePatch -Value $patchContent -NoNewline
    Pop-Location

    $lines = ($patchContent -split "`n").Count
    Write-Host "      [OK] Generated $lines lines" -ForegroundColor Green
    Write-Host "      [OK] Saved to: $sourcePatch" -ForegroundColor Green
    Write-Host ""

} else {
    # Use existing patch mode
    $patchFile = $patch
    if ($patchFile -notmatch '\.patch$') {
        $patchFile = "$patchFile.patch"
    }

    Write-Host "Mode: " -NoNewline
    Write-Host "Use existing patch" -ForegroundColor Yellow
    Write-Host "Patch: $patchFile"
    Write-Host ""

    # Find source patch
    $sourcePatch = $null
    $searchPaths = @(
        $patchFile,
        (Join-Path $sharedDir "patches\$patchFile"),
        (Join-Path $sharedDir $patchFile)
    )

    foreach ($path in $searchPaths) {
        if (Test-Path $path) {
            $sourcePatch = $path
            break
        }
    }

    if (-not $sourcePatch) {
        Write-Host "ERROR: Patch not found" -ForegroundColor Red
        Write-Host "Searched:"
        foreach ($path in $searchPaths) {
            Write-Host "  - $path"
        }
        exit 1
    }

    Write-Host "[1/6] Using existing patch..." -ForegroundColor Cyan
    Write-Host "      [OK] Found: $sourcePatch" -ForegroundColor Green
    Write-Host ""
}

$patchDestGlibBase = "$patchDirBase\$patchFile"
$patchDestGlib = "$patchDirGlib\$patchFile"

# Step 2: Optional reset
if (-not $noReset) {
    Write-Host "[2/6] Resetting to clean state..." -ForegroundColor Cyan
    Push-Location $gvsbuildRoot

    git checkout gvsbuild/projects/glib.py 2>&1 | Out-Null
    git checkout gvsbuild/patches/glib/ 2>&1 | Out-Null
    git checkout gvsbuild/patches/glib-base/ 2>&1 | Out-Null
    git clean -fd gvsbuild/patches/glib/ 2>&1 | Out-Null
    git clean -fd gvsbuild/patches/glib-base/ 2>&1 | Out-Null

    Pop-Location
    Write-Host "      [OK] Reset complete" -ForegroundColor Green
    Write-Host ""
} else {
    Write-Host "[2/6] Skipping reset (use without -noReset to reset)" -ForegroundColor Gray
    Write-Host ""
}

# Step 3: Find insertion point
Write-Host "[3/6] Finding insertion point..." -ForegroundColor Cyan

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
Write-Host "      [OK] Insertion point found" -ForegroundColor Green
Write-Host ""

# Step 4: Copy patch files
Write-Host "[4/6] Copying patch file..." -ForegroundColor Cyan

Copy-Item $sourcePatch $patchDestGlibBase -Force
Copy-Item $sourcePatch $patchDestGlib -Force

if ((Test-Path $patchDestGlibBase) -and (Test-Path $patchDestGlib)) {
    Write-Host "      [OK] Copied to glib-base/" -ForegroundColor Green
    Write-Host "      [OK] Copied to glib/" -ForegroundColor Green
} else {
    Write-Host "      ERROR: Copy failed" -ForegroundColor Red
    exit 1
}
Write-Host ""

# Step 5: Register in glib.py
Write-Host "[5/6] Registering in glib.py..." -ForegroundColor Cyan

$content = Get-Content $glibPy -Raw

# Check if already registered
if ($content -match [regex]::Escape($patchFile)) {
    Write-Host "      [WARN] Already registered" -ForegroundColor Yellow
    Write-Host "      Skipping registration" -ForegroundColor Yellow
} else {
    # Add after the last patch in all occurrences (both classes)
    $pattern = [regex]::Escape("`"$lastPatch`",")
    $replacement = "`"$lastPatch`",`n                `"$patchFile`","

    $content = $content -replace $pattern, $replacement
    Set-Content $glibPy $content -NoNewline

    Write-Host "      [OK] Registered after $lastPatch" -ForegroundColor Green
}
Write-Host ""

# Step 6: Verify
Write-Host "[6/6] Verification..." -ForegroundColor Cyan

$errors = @()

# Check files exist
if (-not (Test-Path $patchDestGlibBase)) { $errors += "Missing: glib-base/$patchFile" }
if (-not (Test-Path $patchDestGlib)) { $errors += "Missing: glib/$patchFile" }

# Check registration count
$verify = Get-Content $glibPy -Raw
$count = ([regex]::Matches($verify, [regex]::Escape($patchFile))).Count

Write-Host "      Files in glib-base/: " -NoNewline
Write-Host "[OK]" -ForegroundColor Green
Write-Host "      Files in glib/: " -NoNewline
Write-Host "[OK]" -ForegroundColor Green
Write-Host "      Registrations in glib.py: " -NoNewline
Write-Host "$count" -ForegroundColor $(if ($count -eq 2) { "Green" } else { "Yellow" })

if ($count -ne 2) {
    Write-Host "      [WARN] Expected 2 (GLibBase + GLib), found $count" -ForegroundColor Yellow
    $errors += "Registration: expected 2, found $count"
}

Write-Host ""
if ($errors.Count -eq 0) {
    Write-Host "=======================================================" -ForegroundColor Green
    Write-Host "                    SUCCESS                            " -ForegroundColor Green
    Write-Host "=======================================================" -ForegroundColor Green
    Write-Host ""
    Write-Host "Patch applied: $patchFile" -ForegroundColor Green
    Write-Host "Next: Run rebuild-glib.ps1 to build with the patch" -ForegroundColor Cyan
    Write-Host ""
    exit 0
} else {
    Write-Host "=======================================================" -ForegroundColor Red
    Write-Host "                    ERRORS FOUND                       " -ForegroundColor Red
    Write-Host "=======================================================" -ForegroundColor Red
    Write-Host ""
    foreach ($error in $errors) {
        Write-Host "  [X] $error" -ForegroundColor Red
    }
    Write-Host ""
    exit 1
}
