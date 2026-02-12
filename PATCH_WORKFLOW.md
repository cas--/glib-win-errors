# Patch Workflow

## Overview

GLib 2.86.3 is tracked as a git submodule at `glib-source/`. Patches are generated from changes made in the submodule and stored in `patches/`.

## Creating/Editing a Patch

### 1. Edit the source file
```bash
cd glib-source
vim glib/giowin32.c
# Make your changes...
cd ..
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

### 4. Commit the patch
```bash
git add patches/003-fix-socket-reregistration.patch
git commit -m "Update socket reregistration fix"
```

### 5. Reset the submodule
```bash
cd glib-source
git checkout -- glib/giowin32.c
cd ..
```

## Creating a Variant (e.g., debug version)

```bash
# Apply and edit existing patch
cd glib-source
git apply ../patches/003-fix-socket-reregistration.patch
vim glib/giowin32.c  # Add debug logging
cd ..

# Generate variant
./generate-patch.sh 003-fix-socket-reregistration-debug

# Reset
cd glib-source && git checkout -- glib/giowin32.c && cd ..
```

## Switching Between Patches

```bash
./switch-patch.sh                    # List available
./switch-patch.sh debug              # Switch to debug variant
./switch-patch.sh 003                # Switch to clean variant
./switch-patch.sh 003 --rebuild      # Switch and rebuild
```

## Applying a Patch to Test Changes

```bash
cd glib-source
git apply ../patches/003-fix-socket-reregistration.patch
# Review the changes
git diff glib/giowin32.c
# Reset when done
git checkout -- glib/giowin32.c
cd ..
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
├── generate-patch.sh        # Generate patch from submodule changes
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
├── glib-source/             # Submodule: glib 2.86.3
└── docker-compose.yml
```

## Benefits of Submodule Approach

- ✅ Version controlled: Pin exact glib version
- ✅ Clean diffs: `git diff` shows exact changes
- ✅ Easy updates: Can pull newer glib versions
- ✅ No duplicates: Don't need separate original files
- ✅ Standard workflow: Use familiar git commands
