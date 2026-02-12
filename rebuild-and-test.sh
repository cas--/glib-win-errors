#!/bin/bash
# Rebuild GLib with local patches and run tests on Windows VM
#
# Usage:
#   ./rebuild-and-test.sh          # Build and test (default)
#   ./rebuild-and-test.sh test     # Test only (skip rebuild)
#   ./rebuild-and-test.sh build    # Build only (skip tests)
#   ./rebuild-and-test.sh debug    # Build and run debug script
#   ./rebuild-and-test.sh patch    # Deploy patch only (no build/test)
#
# Workflow:
#   1. Deploys the active patch (patches/active.patch) to gvsbuild's patches directory
#   2. Ensures the patch is registered in gvsbuild's glib.py project config
#   3. Runs gvsbuild --clean-built --fast-build glib-base glib (~100-120s)
#   4. Runs the pytest test suite and displays results
#
# Prerequisites:
#   - Windows VM running (docker compose up)
#   - ./winssh and ./winscp helpers in place
#   - Active patch selected (use ./switch-patch.sh to switch between variants)
#   - gvsbuild patch registered (done automatically via add-patch.ps1)

set -e

SHARED_DIR="C:/Users/Docker/Desktop/Shared"
LOCAL_SHARED="./shared"
PATCH_FILE="./patches/active.patch"
PATCH_NAME="003-fix-socket-reregistration.patch"
REMOTE_PATCH_DIR="C:/gtk-build/github/gvsbuild/gvsbuild/patches/glib-base"

MODE="${1:-all}"

# ── Validate mode ─────────────────────────────────────────────────────
case "$MODE" in
    all|test|build|debug|patch) ;;
    *)
        echo "Usage: $0 [all|test|build|debug|patch]"
        echo "  all   - Build and test (default)"
        echo "  test  - Test only"
        echo "  build - Build only"
        echo "  debug - Build and run debug script"
        echo "  patch - Deploy patch only"
        exit 1
        ;;
esac

# ── Step 1: Deploy active patch ───────────────────────────────────────
if [ "$MODE" != "test" ]; then
    if [ ! -f "$PATCH_FILE" ]; then
        echo "ERROR: No active patch at $PATCH_FILE"
        echo "Run: ./switch-patch.sh"
        exit 1
    fi

    ACTIVE_VARIANT=$(readlink "$PATCH_FILE")
    echo "=== Step 1: Deploying patch ($ACTIVE_VARIANT) ==="
    ./winscp "$PATCH_FILE" "docker@localhost:$REMOTE_PATCH_DIR/$PATCH_NAME"
    echo "  Deployed to $REMOTE_PATCH_DIR/$PATCH_NAME"

    # Ensure patch is registered in gvsbuild project config
    echo "  Registering patch in gvsbuild..."
    ./winssh "powershell -ExecutionPolicy Bypass -File $SHARED_DIR/add-patch.ps1"

    if [ "$MODE" = "patch" ]; then
        echo ""
        echo "=== Done (patch only) ==="
        exit 0
    fi

    # Rebuild GLib via gvsbuild
    echo ""
    echo "=== Step 2: Rebuilding GLib ==="
    START_TIME=$(date +%s)
    ./winssh "powershell -ExecutionPolicy Bypass -File $SHARED_DIR/rebuild-glib.ps1" 2>&1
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
    ./winssh "powershell -ExecutionPolicy Bypass -Command \"\\\$env:Path = 'C:\\gtk-build\\gtk\\x64\\release\\bin;' + \\\$env:Path; \\\$env:GI_TYPELIB_PATH = 'C:\\gtk-build\\gtk\\x64\\release\\lib\\girepository-1.0'; python $SHARED_DIR/debug_test.py 2>&1\""
else
    echo ""
    echo "=== Step 3: Running tests ==="
    ./winssh "powershell -ExecutionPolicy Bypass -File $SHARED_DIR/test-with-pytest.ps1" 2>&1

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
