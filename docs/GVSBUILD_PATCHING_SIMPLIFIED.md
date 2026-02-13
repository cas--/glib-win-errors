# Simplified gvsbuild Patching

## The Problem (Before)

Previously, patching gvsbuild required:
1. **Multiple scripts** with overlapping functionality
2. **Manual copying** to two directories (`glib-base/` and `glib/`)
3. **Manual registration** in two classes (GLibBase and GLib)
4. **Fragile regex** that could break
5. **No verification** - silent failures

## The Solution (Now)

**One script to rule them all:** `add-patch-clean.ps1`

### What It Does
```
1. [Optional] Reset to clean state (git checkout + clean)
2. Auto-detect last patch (for insertion point)
3. Copy patch to BOTH directories (glib-base/ + glib/)
4. Register in BOTH classes (GLibBase + GLib)
5. Verify everything with clear status
```

### How to Use It

**From Linux (via rebuild-and-test.sh):**
```bash
# Just use the normal workflow - it's automatic!
vim shared/glib-source/glib/giowin32.c
./generate-patch.sh 003
./rebuild-and-test.sh
```

**Directly on Windows VM:**
```powershell
# Simple - auto-finds patch in Shared/
.\add-patch-clean.ps1 -patchPath 003

# With extension
.\add-patch-clean.ps1 -patchPath 003-fix-socket.patch

# Full path
.\add-patch-clean.ps1 -patchPath C:\Users\Docker\Desktop\Shared\myfix.patch

# Skip reset (faster when you know state is clean)
.\add-patch-clean.ps1 -patchPath 003 -noReset
```

### Output Example
```
╔═══════════════════════════════════════════════════════╗
║   GLib Patch Application - gvsbuild                   ║
╚═══════════════════════════════════════════════════════╝

Patch: 003-fix-socket-reregistration.patch
Source: C:\Users\Docker\Desktop\Shared\003-fix-socket-reregistration.patch

[1/5] Resetting to clean state...
      ✓ Reset complete

[2/5] Finding insertion point...
      Last patch: 002-gtask-fix-g_task_run_in_thread.patch
      Will insert: 003-fix-socket-reregistration.patch
      ✓ Insertion point found

[3/5] Copying patch file...
      ✓ Copied to glib-base/
      ✓ Copied to glib/

[4/5] Registering in glib.py...
      ✓ Registered after 002-gtask-fix-g_task_run_in_thread.patch

[5/5] Verification...
      Files in glib-base/: ✓
      Files in glib/: ✓
      Registrations in glib.py: 2

╔═══════════════════════════════════════════════════════╗
║                    SUCCESS ✓                          ║
╚═══════════════════════════════════════════════════════╝

Next: Run rebuild-glib.ps1 to build with the patch
```

## Why Two Directories and Two Classes?

gvsbuild has a quirky design:
- **`GLibBase` class** - Builds GLib from scratch
- **`GLib` class** - Overlay/wrapper that depends on GLibBase

Both need the same patches. The unified script handles this automatically.

## Cleanup

These old scripts are now **deprecated**:
- ❌ `add-patch.ps1`
- ❌ `add-patch-dynamic.ps1`
- ❌ `add-patch-after-002.ps1`
- ❌ `fix-patch-registration.ps1`
- ❌ `fix-glib-py.ps1`

See `shared/DEPRECATED-OLD-SCRIPTS.md` for details.

## Benefits

✅ **One script** instead of 3-5
✅ **Automatic** dual-directory handling
✅ **Automatic** dual-class registration
✅ **Smart** patch path resolution
✅ **Clear** progress and verification
✅ **Safe** with optional reset
✅ **Fast** with `-noReset` flag

No more guessing if patches are applied correctly!
