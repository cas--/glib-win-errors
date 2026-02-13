# Patch Workflow

## Overview

GLib 2.86.3 is tracked as a git subtree at `shared/glib-source/`. Local changes are tracked as regular commits in the main repo, and patches are exported for gvsbuild.

## Creating/Editing a Patch

### 1. Edit the source file
```bash
vim shared/glib-source/glib/giowin32.c
# Make your changes...
```

### 2. Test (auto-generates patch)
```bash
./glib-build-test.sh
# Script auto-generates from git diff, applies, builds, and tests
```

### 3. Review changes
```bash
git diff shared/glib-source/glib/giowin32.c
# Or view generated patch in shared/patches/
```

### 4. Commit the changes
```bash
git add shared/glib-source
git commit -m "Update socket reregistration fix"
```

### 5. Reset the changes (if needed)
```bash
git restore shared/glib-source/glib/giowin32.c
```

## Creating a Variant (e.g., debug version)

```bash
# Create branch for variant
git checkout -b fix-003-debug

# Edit the source (add debug logging)
vim shared/glib-source/glib/giowin32.c

# Test (auto-generates debug patch)
./glib-build-test.sh

# Commit the variant
git add shared/glib-source
git commit -m "Add debug variant of socket reregistration fix"
```

## Testing Different Variants

Use git branches:
```bash
# Switch to debug variant branch
git checkout fix-003-debug
./glib-build-test.sh

# Switch back to main fix
git checkout fix-003
./glib-build-test.sh
```

## Working with Branches for Multiple Fixes

**Independent fixes:**
```bash
# Create separate branches from main
git checkout main
git checkout -b fix-004-buffer-bug

# Make changes in shared/glib-source
vim shared/glib-source/glib/giowin32.c

# Test and commit
./glib-build-test.sh
git commit -am "Fix buffer bug"
```

**Stacked fixes:**
```bash
# Build on previous fix
git checkout glib-socket-fix
git checkout -b glib-socket-plus-buffer

# Make additional changes
vim shared/glib-source/glib/giowin32.c

# Test and commit
./glib-build-test.sh
git commit -am "Add buffer fix on top of socket fix"
```

## Benefits of Subtree Approach

- ✅ Version controlled: Pin exact glib version
- ✅ Clean diffs: `git diff` shows exact changes
- ✅ Local changes tracked: Regular commits in main repo
- ✅ Easy branching: Create fix branches naturally
- ✅ Simplified workflow: Everything in shared/ accessible to Windows VM
- ✅ No copying: Patches directly available in shared/
- ✅ Standard workflow: Use familiar git commands
