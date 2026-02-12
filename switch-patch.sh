#!/bin/bash
# Switch between patch variants
# Usage: ./switch-patch.sh <patch-name> [--rebuild]

PATCH_NAME="$1"

if [ -z "$PATCH_NAME" ]; then
    echo "Available patches:"
    ls patches/*.patch 2>/dev/null | grep -v active.patch | sed 's|patches/||'
    echo ""
    echo "Current: $(readlink patches/active.patch)"
    exit 0
fi

# Support both full name and shortcuts
case "$PATCH_NAME" in
    003|clean|release)
        PATCH_FILE="003-fix-socket-reregistration.patch"
        ;;
    003-debug|debug)
        PATCH_FILE="003-fix-socket-reregistration-debug.patch"
        ;;
    *)
        # Check if it's a full filename
        if [ -f "patches/$PATCH_NAME" ]; then
            PATCH_FILE="$PATCH_NAME"
        else
            echo "ERROR: Patch not found: $PATCH_NAME"
            echo "Run without arguments to see available patches"
            exit 1
        fi
        ;;
esac

PREV=$(readlink patches/active.patch 2>/dev/null)
ln -sf "$PATCH_FILE" patches/active.patch
echo "Switched from ${PREV} to ${PATCH_FILE}"

if [ "$2" = "--rebuild" ]; then
    ./rebuild-and-test.sh
fi
