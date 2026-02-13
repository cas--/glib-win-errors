#!/bin/bash
# Test Twisted GI reactor on Windows with patched GLib

set -e

SHARED_DIR="C:\\Users\\Docker\\Desktop\\Shared"

echo "=== Testing Twisted GI Reactor on Windows ==="

echo "Installing Twisted..."
./winssh "powershell -Command \"
    cd '$SHARED_DIR\\twisted-source'
    uv pip install -e '.[dev,windows-platform,gtk-platform]'
\""

echo
echo "Running non-TLS tests..."
./winssh "powershell -Command \"
    cd '$SHARED_DIR\\twisted-source'
    python -m twisted.trial --reactor=gi twisted.internet.test.test_gireactor twisted.internet.test.test_glibbase
\""

echo
echo "Running TLS/TCP tests..."
./winssh "powershell -Command \"
    cd '$SHARED_DIR\\twisted-source'
    python -m twisted.trial --reactor=gi -e twisted.internet.test.test_newtls twisted.internet.test.test_tcp
\""

echo
echo "=== Tests complete ==="
