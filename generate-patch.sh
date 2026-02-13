#!/bin/bash
# Generate a patch file from glib subtree changes
# Usage: ./generate-patch.sh <patch-name>
#
# Example:
#   # Edit the file first
#   cd shared/glib-source && vim glib/giowin32.c && cd ../..
#
#   # Generate patch
#   ./generate-patch.sh 003-fix-socket-reregistration.patch
#   # or
#   ./generate-patch.sh 003  # Will add standard suffix

set -e

PATCH_NAME="$1"
GLIB_SUBMODULE="./shared/glib-source"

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
SHARED_PATCH_FILE="./shared/patches/$PATCH_NAME"

# Check prerequisites
if [ ! -d "$GLIB_SUBMODULE" ]; then
    echo "ERROR: glib subtree not found at $GLIB_SUBMODULE"
    echo "The directory should exist as part of the git subtree"
    exit 1
fi

# Check for uncommitted changes in subtree
if ! git diff --quiet "$GLIB_SUBMODULE/glib/giowin32.c"; then
    HAS_CHANGES=true
else
    HAS_CHANGES=false
fi

if [ "$HAS_CHANGES" = "false" ]; then
    echo "ERROR: No changes detected in shared/glib-source/glib/giowin32.c"
    echo "Edit it first: cd shared/glib-source && vim glib/giowin32.c"
    exit 1
fi

# Generate unified diff patch from subtree changes
echo "Generating patch: $PATCH_NAME"
echo "  From: shared/glib-source (git diff)"

# Use git diff from root on the subtree path
git diff "$GLIB_SUBMODULE/glib/giowin32.c" > "$PATCH_FILE"

# Also copy to shared/ for Windows VM access
cp "$PATCH_FILE" "$SHARED_PATCH_FILE"

LINE_COUNT=$(wc -l < "$PATCH_FILE")
echo ""
echo "✓ Patch generated:"
echo "    $PATCH_FILE ($LINE_COUNT lines)"
echo "    $SHARED_PATCH_FILE (for Windows VM)"
echo ""

# Show summary of changes
echo "Summary:"
grep -E '^(\+\+\+|---|@@)' "$PATCH_FILE" | head -20

echo ""
echo "Next steps:"
echo "  1. Review the patch: cat $PATCH_FILE"
echo "  2. Add to gvsbuild (Windows VM):"
echo "       ./winssh 'powershell -File \"C:\\Users\\Docker\\Desktop\\Shared\\add-patch-clean.ps1\" -patchPath \"C:\\Users\\Docker\\Desktop\\Shared\\$PATCH_NAME\"'"
echo "  3. Test it: ./rebuild-and-test.sh"
echo "  4. Commit changes: git add shared/glib-source $PATCH_FILE && git commit -m 'Add $(basename $PATCH_FILE .patch)'"
echo "  5. Reset changes: git checkout -- shared/glib-source/glib/giowin32.c"
