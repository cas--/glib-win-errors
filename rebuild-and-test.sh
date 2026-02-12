#!/bin/bash
# Rebuild GLib with local patches and run tests on Windows VM
#
# Usage:
#   ./rebuild-and-test.sh          # Rebuild and test
#   ./rebuild-and-test.sh test     # Test only (skip rebuild)
#   ./rebuild-and-test.sh debug    # Rebuild and run debug script
#
# Workflow:
#   1. Generates a patch from shared/glib-source/giowin32.c vs the original
#   2. Deploys the patch to gvsbuild's patches directory on the Windows VM
#   3. Runs gvsbuild --clean glib (extracts tarball, applies patch, builds)
#   4. Runs the pytest test suite

set -e

SHARED_DIR="C:/Users/Docker/Desktop/Shared"
LOCAL_SHARED="./shared"
PATCH_NAME="003-fix-socket-reregistration.patch"
REMOTE_PATCH_DIR="C:/gtk-build/github/gvsbuild/gvsbuild/patches/glib-base"

ssh_cmd() {
    ./winssh "$@"
}

scp_to() {
    ./winscp "$1" "docker@localhost:$2"
}

scp_from() {
    ./winscp "docker@localhost:$1" "$2"
}

MODE="${1:-all}"

# ── Step 1: Generate and deploy patch ──────────────────────────────────
if [ "$MODE" != "test" ]; then
    echo "=== Step 1: Generating patch ==="

    # Get original source from a clean extract
    # First check if we have a cached copy of the original
    ORIG_FILE="/tmp/giowin32.c.glib-orig"
    if [ ! -f "$ORIG_FILE" ]; then
        echo "  Fetching original giowin32.c from Windows VM..."
        # Run a clean build first to get the original source
        ssh_cmd "cd C:\\gtk-build\\github\\gvsbuild && uv run gvsbuild build --clean glib" 2>&1 | tail -3
        scp_from "C:/gtk-build/build/x64/release/glib-base/glib/giowin32.c" "$ORIG_FILE"
        echo "  Original cached at $ORIG_FILE"
    else
        echo "  Using cached original from $ORIG_FILE"
    fi

    # Generate patch
    PATCH_FILE="/tmp/$PATCH_NAME"
    if diff -u "$ORIG_FILE" "$LOCAL_SHARED/glib-source/giowin32.c" | \
       sed "s|$ORIG_FILE|a/glib/giowin32.c|;s|$LOCAL_SHARED/glib-source/giowin32.c|b/glib/giowin32.c|" > "$PATCH_FILE"; then
        echo "  No changes detected - patch is empty!"
        echo "  Edit shared/glib-source/giowin32.c first."
        exit 1
    fi
    echo "  Patch generated: $(wc -l < "$PATCH_FILE") lines"

    # Deploy patch to Windows VM
    echo ""
    echo "=== Step 2: Deploying patch ==="
    scp_to "$PATCH_FILE" "$REMOTE_PATCH_DIR/$PATCH_NAME"
    echo "  Deployed to $REMOTE_PATCH_DIR/$PATCH_NAME"

    # Rebuild GLib
    echo ""
    echo "=== Step 3: Rebuilding GLib ==="
    START_TIME=$(date +%s)
    ssh_cmd "cd C:\\gtk-build\\github\\gvsbuild && uv run gvsbuild build --clean glib" 2>&1 | tail -5
    END_TIME=$(date +%s)
    echo "  Build took $((END_TIME - START_TIME))s"
fi

# ── Step 4: Run tests ─────────────────────────────────────────────────
if [ "$MODE" = "debug" ]; then
    echo ""
    echo "=== Step 4: Running debug test ==="
    ssh_cmd "powershell -ExecutionPolicy Bypass -Command \"\\\$env:Path = 'C:\\gtk-build\\gtk\\x64\\release\\bin;' + \\\$env:Path; \\\$env:GI_TYPELIB_PATH = 'C:\\gtk-build\\gtk\\x64\\release\\lib\\girepository-1.0'; python $SHARED_DIR/debug_test.py 2>&1\""
else
    echo ""
    echo "=== Step 4: Running tests ==="
    ssh_cmd "powershell -ExecutionPolicy Bypass -File $SHARED_DIR/test-with-pytest.ps1" 2>&1

    echo ""
    echo "Fetching test report..."
    scp_from "$SHARED_DIR/test-report.json" "$LOCAL_SHARED/"

    if [ -f "$LOCAL_SHARED/test-report.json" ] && command -v jq &> /dev/null; then
        echo ""
        echo "=== Test Results ==="
        jq -r '.summary | "  Total: \(.total)  Passed: \(.passed // 0)  Failed: \(.failed // 0)"' "$LOCAL_SHARED/test-report.json"
        echo ""
        jq -r '.tests[] | "  [\(if .outcome == "passed" then "✓" else "✗" end)] \(.nodeid | split("::")[-1]) - \(.outcome) (\(.call.duration // 0 | . * 100 | round / 100)s)"' "$LOCAL_SHARED/test-report.json"

        FAILED=$(jq -r '.tests[] | select(.outcome == "failed") | .call.longrepr' "$LOCAL_SHARED/test-report.json" 2>/dev/null)
        if [ -n "$FAILED" ]; then
            echo ""
            echo "=== Failure Details ==="
            echo "$FAILED"
        fi
    elif [ -f "$LOCAL_SHARED/test-report.json" ]; then
        cat "$LOCAL_SHARED/test-report.json"
    else
        echo "ERROR: Report file not found!"
        exit 1
    fi
fi

echo ""
echo "=== Done ==="
