#!/bin/bash
# Sync GLib source files to/from Windows VM

set -e

DIRECTION="${1:-to-shared}"

if [ "$DIRECTION" != "to-shared" ] && [ "$DIRECTION" != "from-shared" ]; then
    echo "Usage: $0 [to-shared|from-shared]"
    echo "  to-shared: Copy GLib source FROM Windows TO ./shared/glib-source/"
    echo "  from-shared: Copy edited source FROM ./shared/glib-source/ TO Windows"
    exit 1
fi

echo "=== Syncing GLib Source ($DIRECTION) ==="

./winssh "powershell -ExecutionPolicy Bypass -File C:/Users/Docker/Desktop/Shared/sync-glib-source.ps1 -Direction $DIRECTION"

if [ "$DIRECTION" = "to-shared" ]; then
    echo ""
    echo "Files copied to ./shared/glib-source/"
    echo "Edit the files, then run:"
    echo "  ./sync-glib-source.sh from-shared"
elif [ "$DIRECTION" = "from-shared" ]; then
    echo ""
    echo "Files synced back to Windows. Now rebuild:"
    echo "  ./rebuild-glib.sh"
fi
