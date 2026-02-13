# Patch Workflow

## Overview

GLib 2.86.3 is tracked as a git subtree at `shared/glib-source/`. Local changes are tracked as regular commits in the main repo, and patches are exported for gvsbuild.

## Creating/Editing a Patch

### 1. Edit the source file
```bash
cd shared/glib-source
vim glib/giowin32.c
# Make your changes...
cd ../..
```

### 2. Generate the patch
```bash
./generate-patch.sh 003-fix-socket-reregistration
# or with full name:
./generate-patch.sh 003-fix-socket-reregistration.patch
```

### 3. Review and test
```bash
cat patches/003-fix-socket-reregistration.patch
./switch-patch.sh 003
./rebuild-and-test.sh
```

### 4. Commit the changes
```bash
git add shared/glib-source patches/003-fix-socket-reregistration.patch
git commit -m "Update socket reregistration fix"
```

### 5. Reset the changes (if needed)
```bash
git checkout -- shared/glib-source/glib/giowin32.c
```

## Creating a Variant (e.g., debug version)

```bash
# Start from a clean state or existing fix branch
git checkout -b fix-003-debug

# Edit the source
cd shared/glib-source
vim glib/giowin32.c  # Add debug logging
cd ../..

# Generate variant
./generate-patch.sh 003-fix-socket-reregistration-debug

# Commit the variant
git add shared/glib-source patches/003-fix-socket-reregistration-debug.patch
git commit -m "Add debug variant of socket reregistration fix"
```

## Switching Between Patches

```bash
./switch-patch.sh                    # List available
./switch-patch.sh debug              # Switch to debug variant
./switch-patch.sh 003                # Switch to clean variant
./switch-patch.sh 003 --rebuild      # Switch and rebuild
```

## Working with Branches for Multiple Fixes

**Independent fixes:**
```bash
# Create separate branches from main
git checkout main
git checkout -b fix-004-buffer-bug
# Make changes in shared/glib-source
./generate-patch.sh 004
git commit -am "Fix buffer bug"

# Export patch for just this fix
git diff main..fix-004-buffer-bug -- shared/glib-source/ > shared/004.patch
```

**Stacked fixes:**
```bash
# Build on previous fix
git checkout fix-003-socket
git checkout -b fix-003-plus-buffer
# Make additional changes
./generate-patch.sh 003-plus-buffer
git commit -am "Add buffer fix on top of socket fix"

# Export combined patch
git diff main..fix-003-plus-buffer -- shared/glib-source/ > shared/003-plus-buffer.patch
```

## Directory Structure

```
glib-win-errors/
├── README.md
├── PATCH_WORKFLOW.md         # This file
├── NEXT_STEPS.md
├── AGENT.md                  # Agent instructions
├── docs/
│   ├── analysis/            # Deep-dive analysis docs
│   ├── archived/            # Historical/obsolete docs
│   └── DEBUGGING_GUIDE.md
├── generate-patch.sh        # Generate patch from subtree changes
├── switch-patch.sh          # Switch between patch variants
├── rebuild-and-test.sh      # Main build and test workflow
├── winssh                   # SSH wrapper for Windows VM
├── winscp                   # SCP wrapper for Windows VM
├── patches/
│   ├── 003-fix-socket-reregistration.patch
│   ├── 003-fix-socket-reregistration-debug.patch
│   ├── active.patch         # Symlink (not tracked in git)
│   └── test-socket-reregistration.c
├── shared/                  # Windows VM shared folder
│   ├── glib-source/         # Git subtree: GLib 2.86.3
│   ├── twisted-source/      # Git subtree: Twisted trunk
│   ├── *.ps1                # PowerShell scripts
│   ├── *.py                 # Python test files
│   └── *.patch              # Generated patches
└── docker-compose.yml
```

## Benefits of Subtree Approach

- ✅ Version controlled: Pin exact glib version
- ✅ Clean diffs: `git diff` shows exact changes
- ✅ Local changes tracked: Regular commits in main repo
- ✅ Easy branching: Create fix branches naturally
- ✅ Simplified workflow: Everything in shared/ accessible to Windows VM
- ✅ No copying: Patches directly available in shared/
- ✅ Standard workflow: Use familiar git commands
