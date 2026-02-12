#!/bin/bash
# Run GLib tests on Windows VM and fetch results

set -e

SHARED_DIR="C:/Users/Docker/Desktop/Shared"
LOCAL_SHARED="./shared"

echo "=== Running GLib Tests on Windows VM ==="

# Run tests on Windows
echo "Running tests via SSH..."
./winssh "powershell -ExecutionPolicy Bypass -File $SHARED_DIR/test-with-pytest.ps1"

# Fetch the report
echo -e "\nFetching test report..."
./winscp "docker@localhost:$SHARED_DIR/test-report.json" "$LOCAL_SHARED/"

# Display results
if [ -f "$LOCAL_SHARED/test-report.json" ]; then
    echo -e "\n=== Test Results ==="

    # Extract key info using jq if available
    if command -v jq &> /dev/null; then
        echo "Summary:"
        jq -r '.summary | "  Total: \(.total)  Passed: \(.passed // 0)  Failed: \(.failed // 0)"' "$LOCAL_SHARED/test-report.json"

        echo -e "\nTest Details:"
        jq -r '.tests[] | "  [\(if .outcome == "passed" then "✓" else "✗" end)] \(.nodeid) - \(.outcome) (\(.call.duration // 0)s)"' "$LOCAL_SHARED/test-report.json"

        # Show failure details if any
        FAILURES=$(jq -r '.tests[] | select(.outcome == "failed") | .call.longrepr' "$LOCAL_SHARED/test-report.json" 2>/dev/null)
        if [ -n "$FAILURES" ]; then
            echo -e "\nFailure Details:"
            echo "$FAILURES"
        fi
    else
        echo "Install 'jq' for formatted output, or view: $LOCAL_SHARED/test-report.json"
        cat "$LOCAL_SHARED/test-report.json"
    fi
else
    echo "ERROR: Report file not found!"
    exit 1
fi
