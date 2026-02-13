#!/bin/bash
# Rebuild GLib with local patches and run tests on Windows VM
#
# Usage:
#   ./rebuild-and-test.sh [mode]             # Auto-generate from working tree
#   ./rebuild-and-test.sh test               # Test only (no build)
#   ./rebuild-and-test.sh build              # Build only (no test)
#
# Workflow:
#   1. Auto-generates patch from shared/glib-source/ git diff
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

# ── Validate mode ─────────────────────────────────────────────────────
case "$MODE" in
    all|test|build|debug) ;;
    *)
        echo "Usage: $0 [mode]"
        echo "  $0          # Auto-generate + build + test (default)"
        echo "  $0 test     # Test only (skip build)"
        echo "  $0 build    # Build only (skip test)"
        echo "  $0 debug    # Build + run debug test"
        exit 1
        ;;
esac

# ── Step 1: Generate and apply patch ──────────────────────────────────
if [ "$MODE" != "test" ]; then
    echo "=== Step 1: Generating and applying patch ==="

    # Unified script does: git diff → generate → copy → register
    ./winssh "powershell -ExecutionPolicy Bypass -File $SHARED_DIR/scripts/apply-glib-patch.ps1 -source glib-source"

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
