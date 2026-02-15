#!/bin/bash
# Test multiple GLib commits against Twisted tests
# Stays on current HEAD, generates patches for each commit
# Saves results to shared/ for access from both Linux and Windows

set -e

# Default commits to test (override with arguments)
if [ $# -eq 0 ]; then
    COMMITS=("43197f6" "634ed24" "5216bde" "7ff0de0" "87359f3")
    COMMIT_NAMES=("vanilla_43197f6" "baseline_634ed24" "suppression_5216bde" "stickiness_7ff0de0" "current_87359f3")
else
    COMMITS=("$@")
    COMMIT_NAMES=()
    for commit in "${COMMITS[@]}"; do
        COMMIT_NAMES+=("$(echo "$commit" | cut -c1-7)")
    done
fi

RESULTS_DIR="./test-results/$(date +%Y-%m-%dT%H%M%S)"
VANILLA_BASELINE=$(git log --format='%H' --reverse -- shared/glib-source/glib/giowin32.c | head -1)

mkdir -p "$RESULTS_DIR"
mkdir -p "./shared/dll-temp"  # Temp location for DLL copies

# Log entire run to file (including summary)
exec > >(tee "$RESULTS_DIR/run.log") 2>&1

echo "==================================================================="
echo "Multi-Commit GLib Testing"
echo "==================================================================="
echo "Commits to test: ${#COMMITS[@]}"
echo "Results: $RESULTS_DIR"
echo "Vanilla baseline: $(echo $VANILLA_BASELINE | cut -c1-7)"
echo "==================================================================="
echo ""

# Start timing
START_TIME=$(date +%s)

for i in "${!COMMITS[@]}"; do
    COMMIT="${COMMITS[$i]}"
    NAME="${COMMIT_NAMES[$i]}"

    COMMIT_START=$(date +%s)

    echo ""
    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
    echo "[$((i+1))/${#COMMITS[@]}] Testing: $COMMIT ($NAME)"
    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"

    # Build GLib with this commit (glib-build-test.sh handles patch generation & cleanup)
    echo ""
    echo "▶ Building GLib from commit $COMMIT (timeout: 6m)..."
    if timeout 360 ./glib-build-test.sh build "$COMMIT" > "$RESULTS_DIR/${NAME}_build.log" 2>&1; then
        echo "✓ Build completed"

        # Save the patch that was generated (if any)
        if [ -f shared/patches/003-fix-socket-reregistration.patch ]; then
            cp shared/patches/003-fix-socket-reregistration.patch "$RESULTS_DIR/${NAME}.patch"
            PATCH_LINES=$(wc -l < "$RESULTS_DIR/${NAME}.patch")
            echo "✓ Saved patch ($PATCH_LINES lines)"
        else
            echo "# Vanilla GLib - no patches" > "$RESULTS_DIR/${NAME}.patch"
            echo "✓ Vanilla build (no patches)"
        fi
    else
        EXIT_CODE=$?
        if [ $EXIT_CODE -eq 124 ]; then
            echo "✗ Build timed out (>6m)"
            echo "Build timed out at $(date)" > "$RESULTS_DIR/${NAME}_TIMEOUT.txt"
        else
            echo "✗ Build failed"
            echo "Build failed at $(date)" > "$RESULTS_DIR/${NAME}_FAILED.txt"
        fi
        continue
    fi

    # Save the built DLL (copy to shared/ via PowerShell, then move to results)
    echo ""
    echo "▶ Saving DLL..."
    TEMP_DLL="./shared/dll-temp/${NAME}_glib-2.0-0.dll"
    if ./winssh "powershell -Command \"Copy-Item C:\\gtk-build\\gtk\\x64\\release\\bin\\glib-2.0-0.dll C:\\Users\\Docker\\Desktop\\Shared\\dll-temp\\${NAME}_glib-2.0-0.dll -Force\"" 2>&1 > /dev/null; then
        if [ -f "$TEMP_DLL" ]; then
            mv "$TEMP_DLL" "$RESULTS_DIR/${NAME}_glib-2.0-0.dll"
            DLL_SIZE=$(ls -lh "$RESULTS_DIR/${NAME}_glib-2.0-0.dll" | awk '{print $5}')
            echo "✓ DLL saved ($DLL_SIZE)"
        else
            echo "✗ DLL not found in shared/"
        fi
    else
        echo "✗ DLL copy failed"
    fi

    # Run Twisted tests
    echo ""
    echo "▶ Running Twisted tests (timeout: 8m)..."
    if timeout 480 ./winssh "cd C:\\Users\\Docker\\Desktop\\Shared && python -m pytest twisted-source/src/twisted/internet/test/test_tcp.py twisted-source/src/twisted/internet/test/test_newtls.py -v --tb=short" > "$RESULTS_DIR/${NAME}_twisted.log" 2>&1; then
        echo "✓ Tests completed"
    else
        EXIT_CODE=$?
        if [ $EXIT_CODE -eq 124 ]; then
            echo "✗ Tests timed out (>8m)"
            echo "Tests timed out at $(date)" > "$RESULTS_DIR/${NAME}_TEST_TIMEOUT.txt"
        else
            echo "✗ Tests had failures (check log)"
        fi
    fi

    COMMIT_END=$(date +%s)
    COMMIT_ELAPSED=$((COMMIT_END - COMMIT_START))
    echo ""
    echo "✓ Completed: $COMMIT ($NAME) in ${COMMIT_ELAPSED}s ($((COMMIT_ELAPSED / 60))m $((COMMIT_ELAPSED % 60))s)"

    # Save timing
    echo "$COMMIT_ELAPSED" > "$RESULTS_DIR/${NAME}_time.txt"
done

END_TIME=$(date +%s)
TOTAL_ELAPSED=$((END_TIME - START_TIME))

echo ""
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
echo "All Tests Complete - Total time: ${TOTAL_ELAPSED}s ($((TOTAL_ELAPSED / 60))m $((TOTAL_ELAPSED % 60))s)"
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
echo ""

# Generate summary
echo "SUMMARY"
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
echo ""

for i in "${!COMMITS[@]}"; do
    COMMIT="${COMMITS[$i]}"
    NAME="${COMMIT_NAMES[$i]}"

    printf "%-15s %s\n" "[$NAME]" "$COMMIT"

    # Build status
    if [ -f "$RESULTS_DIR/${NAME}_TIMEOUT.txt" ]; then
        printf "  %-12s %s\n" "Build:" "⏱️  TIMEOUT"
    elif [ -f "$RESULTS_DIR/${NAME}_FAILED.txt" ]; then
        printf "  %-12s %s\n" "Build:" "❌ FAILED"
    else
        printf "  %-12s %s\n" "Build:" "✓ OK"
    fi

    # Patch info
    if [ -f "$RESULTS_DIR/${NAME}.patch" ]; then
        PATCH_LINES=$(wc -l < "$RESULTS_DIR/${NAME}.patch")
        if [ $PATCH_LINES -gt 1 ]; then
            printf "  %-12s %s\n" "Patch:" "$PATCH_LINES lines"
        else
            printf "  %-12s %s\n" "Patch:" "vanilla"
        fi
    fi

    # DLL info
    if [ -f "$RESULTS_DIR/${NAME}_glib-2.0-0.dll" ]; then
        DLL_SIZE=$(ls -lh "$RESULTS_DIR/${NAME}_glib-2.0-0.dll" | awk '{print $5}')
        printf "  %-12s %s\n" "DLL:" "$DLL_SIZE"
    fi

    # Test results
    if [ -f "$RESULTS_DIR/${NAME}_TEST_TIMEOUT.txt" ]; then
        printf "  %-12s %s\n" "Tests:" "⏱️  TIMEOUT"
    elif [ -f "$RESULTS_DIR/${NAME}_twisted.log" ]; then
        # Parse pytest summary line (e.g., "=== 5 passed, 2 failed in 45.23s ===")
        SUMMARY=$(grep -E "^=+.*passed.*in.*=+$" "$RESULTS_DIR/${NAME}_twisted.log" | tail -1)
        if [ -n "$SUMMARY" ]; then
            # Extract passed/failed counts
            PASSED=$(echo "$SUMMARY" | grep -oP '\d+(?= passed)' || echo "0")
            FAILED=$(echo "$SUMMARY" | grep -oP '\d+(?= failed)' || echo "0")
            printf "  %-12s %s passed, %s failed\n" "Tests:" "$PASSED" "$FAILED"
        else
            printf "  %-12s %s\n" "Tests:" "incomplete/no summary"
        fi

        # Key test indicators
        if grep -q "test_connectionLostAfterPausedTransport.*PASSED" "$RESULTS_DIR/${NAME}_twisted.log"; then
            printf "  %-12s %s\n" "" "✓ connectionLost"
        elif grep -q "test_connectionLostAfterPausedTransport.*FAILED" "$RESULTS_DIR/${NAME}_twisted.log"; then
            printf "  %-12s %s\n" "" "✗ connectionLost"
        fi
    fi

    # Timing
    if [ -f "$RESULTS_DIR/${NAME}_time.txt" ]; then
        ELAPSED=$(cat "$RESULTS_DIR/${NAME}_time.txt")
        printf "  %-12s %sm %ss\n" "Time:" "$((ELAPSED / 60))" "$((ELAPSED % 60))"
    fi

    echo ""
done

echo "Results saved to: $RESULTS_DIR"
echo "  - Run log: run.log (this output)"
echo "  - Build logs: *_build.log"
echo "  - Test logs: *_twisted.log"
echo "  - Patches: *.patch"
echo "  - DLLs: *_glib-2.0-0.dll"
echo ""

# Cleanup
rm -rf ./shared/dll-temp
