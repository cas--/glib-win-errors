#!/bin/bash
# Rebuild GLib with local patches and run tests on Windows VM
#
# Usage:
#   ./glib-build-test.sh [mode] [commit]    # Specify mode and optional commit
#   ./glib-build-test.sh                    # Working tree + build + test
#   ./glib-build-test.sh patch              # Generate patch from working tree
#   ./glib-build-test.sh build HEAD         # Build specific commit
#   ./glib-build-test.sh test               # Test only (no build)
#
# Workflow:
#   1. Auto-generates patch from shared/glib-source/ git diff (Linux only)
#   2. Applies to gvsbuild (copy + register) via Windows script
#   3. Rebuilds GLib (~100-120s)
#   4. Runs pytest test suite
#
# Prerequisites:
#   - Windows VM running (docker compose up)
#   - ./winssh and ./winscp helpers in place
#   - Changes in shared/glib-source/glib/giowin32.c

set -e

SHARED_DIR="C:/Users/Docker/Desktop/Shared"
LOCAL_SHARED="./shared"

# Parse arguments
MODE="${1:-all}"
COMMIT="${2:-}"  # Optional commit/ref to generate patch from

# ── Validate mode ─────────────────────────────────────────────────────
case "$MODE" in
    all|patch|test|build) ;;
    *)
        echo "Usage: $0 [mode] [commit]"
        echo "  $0              # Working tree + build + test (default)"
        echo "  $0 patch        # Generate patch from working tree"
        echo "  $0 patch HEAD   # Generate patch from HEAD commit"
        echo "  $0 build abc123 # Build specific commit"
        echo "  $0 test         # Test only (skip patch/build)"
        exit 1
        ;;
esac

# ── Step 1: Generate patch ────────────────────────────────────────────
if [ "$MODE" != "test" ]; then
    echo "=== Step 1: Generating patch ==="

    # Generate patch on Linux (glib-source is a subtree, no .git on Windows)
    # Find the subtree merge commit (first commit that added giowin32.c)
    BASELINE=$(git log --format='%H' --reverse -- shared/glib-source/glib/giowin32.c | head -1)
    mkdir -p shared/patches

    # Generate patch from commit or working tree
    if [ -n "$COMMIT" ]; then
        # Validate commit exists
        if ! git rev-parse --verify "$COMMIT" &>/dev/null; then
            echo "  ERROR: Invalid commit: $COMMIT"
            exit 1
        fi
        echo "  Source: commit $COMMIT"
        git diff "$BASELINE" "$COMMIT" -- shared/glib-source/glib/giowin32.c \
            | sed 's|a/shared/glib-source/|a/|;s|b/shared/glib-source/|b/|' \
            > shared/patches/003-fix-socket-reregistration.patch
    else
        echo "  Source: working tree"
        git diff "$BASELINE" -- shared/glib-source/glib/giowin32.c \
            | sed 's|a/shared/glib-source/|a/|;s|b/shared/glib-source/|b/|' \
            > shared/patches/003-fix-socket-reregistration.patch
    fi

    PATCH_LINES=$(wc -l < shared/patches/003-fix-socket-reregistration.patch)
    echo "  Generated patch ($PATCH_LINES lines)"

    if [ "$PATCH_LINES" -eq 0 ]; then
        echo "  WARNING: Empty patch - no changes in glib/giowin32.c"
        echo "  Cleaning up existing patches (will test vanilla GLib)"
        rm -f shared/patches/003-fix-socket-reregistration.patch

        # Reset gvsbuild patches on Windows
        ./winssh "powershell -ExecutionPolicy Bypass -Command \"cd C:\gtk-build\github\gvsbuild; git checkout gvsbuild/projects/glib.py gvsbuild/patches/glib/ gvsbuild/patches/glib-base/ 2>&1 | Out-Null; git clean -fd gvsbuild/patches/glib/ gvsbuild/patches/glib-base/ 2>&1 | Out-Null\""
        echo "  Patches removed from gvsbuild"
    fi

    if [ "$MODE" = "patch" ]; then
        echo ""
        echo "=== Done (patch only) ==="
        if [ "$PATCH_LINES" -gt 0 ]; then
            echo "  Patch: shared/patches/003-fix-socket-reregistration.patch"
        else
            echo "  No patch (testing vanilla GLib)"
        fi
        exit 0
    fi
fi

# ── Step 2: Apply patch and rebuild ───────────────────────────────────
if [ "$MODE" != "test" ]; then
    # Only apply patch if it exists and has content
    if [ -f shared/patches/003-fix-socket-reregistration.patch ]; then
        echo ""
        echo "=== Step 2: Applying patch on Windows ==="
        ./winssh "powershell -ExecutionPolicy Bypass -File $SHARED_DIR/scripts/apply-glib-patch.ps1 -patch 003-fix-socket-reregistration"
    else
        echo ""
        echo "=== Step 2: Skipping patch application (vanilla build) ==="
    fi

    # Rebuild GLib via gvsbuild
    echo ""
    echo "=== Step 3: Rebuilding GLib ==="
    START_TIME=$(date +%s)
    ./winssh "powershell -ExecutionPolicy Bypass -File $SHARED_DIR/scripts/rebuild-glib.ps1" 2>&1
    END_TIME=$(date +%s)
    echo "  Build took $((END_TIME - START_TIME))s"

    if [ "$MODE" = "build" ]; then
        echo ""
        echo "=== Done (build only) ==="
        exit 0
    fi
fi

# ── Step 4: Run tests ─────────────────────────────────────────────────
echo ""
echo "=== Step 4: Running tests ==="
./winssh "powershell -ExecutionPolicy Bypass -File $SHARED_DIR/scripts/test-glib.ps1" 2>&1

echo ""
echo "Fetching test report..."
./winscp "docker@localhost:$SHARED_DIR/test-report.json" "$LOCAL_SHARED/" 2>/dev/null

if [ -f "$LOCAL_SHARED/test-report.json" ] && command -v jq &> /dev/null; then
    echo ""
    echo "=== Test Results ==="
    jq -r '.summary | "  Total: \(.total)  Passed: \(.passed // 0)  Failed: \(.failed // 0)"' "$LOCAL_SHARED/test-report.json"
    echo ""
    jq -r '.tests[] | "  [\(if .outcome == "passed" then "PASS" else "FAIL" end)] \(.nodeid | split("::")[-1]) (\(.call.duration // 0 | . * 100 | round / 100)s)"' "$LOCAL_SHARED/test-report.json"

    FAILED=$(jq -r '.tests[] | select(.outcome == "failed") | .call.longrepr' "$LOCAL_SHARED/test-report.json" 2>/dev/null)
    if [ -n "$FAILED" ]; then
        echo ""
        echo "=== Failure Details ==="
        echo "$FAILED"
    fi
elif [ -f "$LOCAL_SHARED/test-report.json" ]; then
    echo "(install jq for formatted output)"
    cat "$LOCAL_SHARED/test-report.json"
else
    echo "ERROR: Report file not found!"
    exit 1
fi

echo ""
echo "=== Done ==="
