# Testing Setup - GLib Windows Socket Bug

## Quick Start

The bug has been **fixed** and all 3 tests pass. To rebuild and test:

```bash
# Full cycle: generate patch, deploy, build, test (~2 min)
./rebuild-and-test.sh

# Test only (skip rebuild)
./rebuild-and-test.sh test

# Build only
./rebuild-and-test.sh build

# Deploy patch without building
./rebuild-and-test.sh patch
```

## Current Status

### Fix Applied - ALL TESTS PASS

```
Total: 3  Passed: 3  Failed: 0  (0.17s)

[PASS] test_01_basic_out_event (0.0s)
[PASS] test_02_reregistration_out_event (0.0s)
[PASS] test_03_rapid_reregistration (0.01s)
```

### The Fix (4 changes to `giowin32.c`)

**1. Reset `event_mask` in `create_watch()`** - Forces `WSAEventSelect` to be re-called when a new watch is created for a socket that previously had a watch. Without this, the cached mask matches and `WSAEventSelect` is skipped.

**2. Fix WSAEventSelect failure handling in `prepare()`** - Only update `channel->event_mask` when `WSAEventSelect` succeeds (`!= SOCKET_ERROR` instead of `== SOCKET_ERROR`).

**3. Remove `ever_writable` guard on `WSASetEvent` in `prepare()`** - For already-connected sockets, `FD_WRITE` is edge-triggered (only fires on connect or after `WSAEWOULDBLOCK` recovery). New watches start with `ever_writable=0`, so the manual `WSASetEvent` fallback must fire regardless.

**4. Handle manually-set events in `check()`** - Detect when `WSASetEvent` was called manually (revents set but no network events, FD_WRITE in mask, not yet writable). Set `ever_writable=TRUE` and `ResetEvent` to prevent busy-looping.

**5. Reset `event_mask` in `finalize()`** - Belt-and-suspenders: clear mask when a socket watch is destroyed.

### Root Cause

`WSAEventSelect` with `FD_WRITE` is **edge-triggered** on Windows - it only fires on state transitions (connect completion, or after `WSAEWOULDBLOCK` recovery), not when the socket is already writable. GLib handles this with an `ever_writable` flag + `WSASetEvent` workaround, but:

1. After `source_remove()` + `io_add_watch()`, `WSAEventSelect` wasn't re-called (cached mask matched)
2. Even when it was called, new watches start with `ever_writable=0`, so the `WSASetEvent` fallback didn't trigger
3. `FD_WRITE` never fires because the socket is already connected and writable

## Development Workflow

### Edit → Build → Test Cycle

```bash
# 1. Edit the source file on Linux
vim ./shared/glib-source/giowin32.c

# 2. Rebuild and test (generates patch, deploys, builds, tests)
./rebuild-and-test.sh
```

### How the Build Pipeline Works

```
Linux Host                              Windows VM
──────────                              ──────────
shared/glib-source/giowin32.c
    │
    ├─ diff against /tmp/giowin32.c.glib-orig
    │  (original from GLib 2.86.3 tarball)
    │
    ├─ Generate unified diff patch
    │
    ├── SCP ──► gvsbuild/patches/glib-base/003-fix-socket-reregistration.patch
    │
    ├── SSH ──► add-patch.ps1 (register in glib.py if needed)
    │
    ├── SSH ──► rebuild-glib.ps1
    │           └─ gvsbuild --clean-built --fast-build glib-base glib
    │              ├─ Extracts glib-2.86.3 tarball
    │              ├─ Applies our patch automatically
    │              └─ Builds with meson/ninja (~100-120s)
    │
    ├── SSH ──► test-with-pytest.ps1
    │           └─ pytest test_glib_with_pytest.py
    │
    └── SCP ◄── test-report.json
        │
        └─ Display formatted results
```

### Key Detail: gvsbuild Patch System

We use gvsbuild's built-in patch system rather than modifying source directly. This is necessary because gvsbuild always re-extracts the source tarball, overwriting any direct edits.

- Patch file: `gvsbuild/patches/glib-base/003-fix-socket-reregistration.patch`
- Registered in: `gvsbuild/projects/glib.py` → `GLibBase` class `patches` list
- **Important:** Only add to `GLibBase`, NOT `GLib` (the overlay class uses a different patches dir)

## Environment Setup

### Windows VM
- Docker Compose: `docker compose up -d`
- SSH: `./winssh <command>` (docker@localhost:2222, password: admin)
- SCP: `./winscp <src> <dest>`
- Shared folder: `C:\Users\Docker\Desktop\Shared` ↔ `./shared/`
- GLib built from source via gvsbuild
- Python 3.13+ with PyGObject

### Linux Host Requirements
- `sshpass` - SSH with password
- `jq` - Format JSON test reports (optional but recommended)

### Environment Variables (set by test-with-pytest.ps1)
```powershell
$env:Path = "C:\gtk-build\gtk\x64\release\bin;" + $env:Path
$env:GI_TYPELIB_PATH = "C:\gtk-build\gtk\x64\release\lib\girepository-1.0"
```

## Files

### Scripts (Linux)
| File | Purpose |
|------|---------|
| `rebuild-and-test.sh` | Main workflow: patch → build → test |
| `run-windows-tests.sh` | Run tests only (simpler) |
| `sync-glib-source.sh` | Sync glib source to/from Windows |
| `winssh` | SSH wrapper for Windows VM |
| `winscp` | SCP wrapper for Windows VM |

### Scripts (Windows, in shared/)
| File | Purpose |
|------|---------|
| `rebuild-glib.ps1` | Run gvsbuild build |
| `test-with-pytest.ps1` | Run pytest and generate report |
| `add-patch.ps1` | Register patch in gvsbuild config |
| `setup-windows.ps1` | Initial environment setup |
| `debug_test.py` | Minimal debug test with g_print output |

### Test Files
| File | Purpose |
|------|---------|
| `shared/test_glib_with_pytest.py` | Pytest suite (3 tests) |
| `shared/test-report.json` | Last test results (JSON) |

### Source
| File | Purpose |
|------|---------|
| `shared/glib-source/giowin32.c` | Modified GLib source (edit this) |
| `/tmp/giowin32.c.glib-orig` | Original unpatched source (diff baseline) |

## Troubleshooting

### Build says "no changes detected"
- Ensure you edited `shared/glib-source/giowin32.c`, not some other copy
- The diff is against `/tmp/giowin32.c.glib-orig` - make sure it exists

### Patch not being applied
- Check `add-patch.ps1` output for "Patch appears 1 time(s)"
- If 0 or 2+, the patch registration is wrong - check `glib.py` on the VM

### Tests hang or timeout
- Verify GLib DLLs are in PATH
- Check `GI_TYPELIB_PATH` is set
- Ensure PyGObject wheel is installed (run `setup-windows.ps1`)

### Can't SSH to Windows
- Check Docker Compose is running: `docker compose ps`
- Verify port 2222: `docker compose port windows-vm 22`
- Try manual: `./winssh whoami`

### Original source file missing
```bash
# Fetch from a clean gvsbuild build:
./winssh "cd C:\\gtk-build\\github\\gvsbuild && uv run gvsbuild build --clean-built glib-base"
./winscp docker@localhost:C:/gtk-build/build/x64/release/glib-base/glib/giowin32.c /tmp/giowin32.c.glib-orig
```

## Next Steps

- [ ] Remove debug `g_print` statements from giowin32.c for a clean upstream patch
- [ ] Test with Deluge/Twisted to verify the fix works end-to-end
- [ ] Prepare patch for upstream GLib submission (GitLab MR)
- [ ] Consider also applying Patch 4 (FD_CLOSE sticky) from PATCHES_TO_TRY.md
