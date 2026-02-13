#!/bin/bash
# Rebuild GLib with local patches and run tests on Windows VM
#
# Usage:
#   ./rebuild-and-test.sh [patch-name] [mode]
#   ./rebuild-and-test.sh                    # Auto-generate from working tree + build + test
#   ./rebuild-and-test.sh 003                # Use specific patch + build + test
#   ./rebuild-and-test.sh 003 test           # Use patch, test only (no build)
#   ./rebuild-and-test.sh 003 build          # Use patch, build only (no test)
#   ./rebuild-and-test.sh 003 patch          # Apply patch only
#
# Workflow:
#   1. Generates patch from shared/glib-source/ changes (or uses specified patch)
#   2. Applies patch to gvsbuild (copies + registers)
#   3. Rebuilds GLib (~100-120s)
#   4. Runs pytest test suite
#
# Prerequisites:
#   - Windows VM running (docker compose up)
#   - ./winssh and ./winscp helpers in place

set -e

SHARED_DIR="C:/Users/Docker/Desktop/Shared"
LOCAL_SHARED="./shared"

# Parse arguments
if [ -z "$1" ] || [[ "$1" =~ ^(all|test|build|debug|patch)$ ]]; then
    # No patch name, auto-generate
    PATCH_NAME="003-fix-socket-reregistration.patch"
    MODE="${1:-all}"
    AUTO_GENERATE=true
else
    # Patch name provided
    PATCH_NAME="$1"
    [[ ! "$PATCH_NAME" =~ \.patch$ ]] && PATCH_NAME="${PATCH_NAME}.patch"
    MODE="${2:-all}"
    AUTO_GENERATE=false
fi

# ── Validate mode ─────────────────────────────────────────────────────
case "$MODE" in
    all|test|build|debug|patch) ;;
    *)
        echo "Usage: $0 [patch-name] [mode]"
        echo "  $0              # Auto-generate + build + test"
        echo "  $0 003          # Use patch + build + test"
        echo "  $0 003 test     # Use patch, test only"
        echo "  $0 003 build    # Use patch, build only"
        echo "  $0 003 patch    # Apply patch only"
        exit 1
        ;;
esac

# ── Step 1: Generate/Deploy patch ─────────────────────────────────────
if [ "$MODE" != "test" ]; then
    if [ "$AUTO_GENERATE" = true ]; then
        echo "=== Step 1: Generating patch from working tree ==="
        ./generate-patch.sh 003
    else
        echo "=== Step 1: Using patch: $PATCH_NAME ==="
    fi

    # Apply patch to gvsbuild
    ./winssh "powershell -ExecutionPolicy Bypass -File $SHARED_DIR/scripts/add-patch-clean.ps1 -patchPath patches/$PATCH_NAME"

    if [ "$MODE" = "patch" ]; then
        echo ""
        echo "=== Done (patch only) ==="
        exit 0
    fi

    # Rebuild GLib via gvsbuild
    echo ""
    echo "=== Step 2: Rebuilding GLib ==="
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

# ── Step 3: Run tests ────────────────────────────────────────────────
if [ "$MODE" = "debug" ]; then
    echo ""
    echo "=== Step 3: Running debug test ==="
    ./winssh "powershell -ExecutionPolicy Bypass -Command \"\\\$env:Path = 'C:\\gtk-build\\gtk\\x64\\release\\bin;' + \\\$env:Path; \\\$env:GI_TYPELIB_PATH = 'C:\\gtk-build\\gtk\\x64\\release\\lib\\girepository-1.0'; python $SHARED_DIR/tests/debug_test.py 2>&1\""
else
    echo ""
    echo "=== Step 3: Running tests ==="
    ./winssh "powershell -ExecutionPolicy Bypass -File $SHARED_DIR/scripts/test-with-pytest.ps1" 2>&1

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
fi

echo ""
echo "=== Done ==="
