#!/bin/bash
# Generate a patch file from glib submodule changes
# Usage: ./generate-patch.sh <patch-name>
#
# Example:
#   # Edit the file first
#   cd glib-source && vim glib/giowin32.c && cd ..
#
#   # Generate patch
#   ./generate-patch.sh 003-fix-socket-reregistration.patch
#   # or
#   ./generate-patch.sh 003  # Will add standard suffix

set -e

PATCH_NAME="$1"
GLIB_SUBMODULE="./glib-source"

if [ -z "$PATCH_NAME" ]; then
    echo "Usage: $0 <patch-name>"
    echo ""
    echo "Examples:"
    echo "  $0 003-fix-socket-reregistration.patch"
    echo "  $0 003  (will add .patch suffix)"
    echo "  $0 004-new-fix"
    echo ""
    echo "Existing patches:"
    ls patches/*.patch 2>/dev/null | grep -v active.patch | sed 's|patches/||' || echo "  (none)"
    exit 1
fi

# Add .patch suffix if not present
if [[ ! "$PATCH_NAME" =~ \.patch$ ]]; then
    PATCH_NAME="${PATCH_NAME}.patch"
fi

PATCH_FILE="./patches/$PATCH_NAME"

# Check prerequisites
if [ ! -d "$GLIB_SUBMODULE" ]; then
    echo "ERROR: glib submodule not found at $GLIB_SUBMODULE"
    echo "Run: git submodule update --init"
    exit 1
fi

# Check for uncommitted changes in submodule
cd "$GLIB_SUBMODULE"
if ! git diff --quiet glib/giowin32.c; then
    HAS_CHANGES=true
else
    HAS_CHANGES=false
fi
cd ..

if [ "$HAS_CHANGES" = "false" ]; then
    echo "ERROR: No changes detected in glib-source/glib/giowin32.c"
    echo "Edit it first: cd glib-source && vim glib/giowin32.c"
    exit 1
fi

# Generate unified diff patch from submodule
echo "Generating patch: $PATCH_NAME"
echo "  From: glib-source (git diff)"

cd "$GLIB_SUBMODULE"
git diff glib/giowin32.c > "../$PATCH_FILE"
cd ..

LINE_COUNT=$(wc -l < "$PATCH_FILE")
echo ""
echo "✓ Patch generated: $PATCH_FILE ($LINE_COUNT lines)"
echo ""

# Show summary of changes
echo "Summary:"
grep -E '^(\+\+\+|---|@@)' "$PATCH_FILE" | head -20

echo ""
echo "Next steps:"
echo "  1. Review the patch: cat $PATCH_FILE"
echo "  2. Switch to it: ./switch-patch.sh $(basename $PATCH_FILE .patch)"
echo "  3. Test it: ./rebuild-and-test.sh"
echo "  4. Commit patch: git add $PATCH_FILE && git commit -m 'Add $(basename $PATCH_FILE .patch)'"
echo "  5. Reset submodule: cd glib-source && git checkout -- glib/giowin32.c && cd .."
