#!/bin/bash
# Test Twisted GI reactor on Windows with patched GLib
# Runs comprehensive test suite: smoke + non-TLS + TLS/TCP

set -e

SHARED_DIR="C:\\Users\\Docker\\Desktop\\Shared"

echo "=== Testing Twisted GI Reactor on Windows ==="
echo

# Run comprehensive test suite
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
"$SCRIPT_DIR/winssh" "powershell -ExecutionPolicy Bypass -File $SHARED_DIR/scripts/test-twisted.ps1"

echo
echo "=== Tests complete ==="
