# Agent Context: GLib Windows Socket Bug Investigation

## Project Purpose

Minimal reproduction and fix development for GLib's broken socket event delivery on Windows. This affects Twisted's GI/GTK reactor and prevents Deluge GTK UI from working on Windows.

## Key Problem

GLib's `giowin32.c` fails to deliver socket events after `source_remove`/`io_add_watch` cycles, causing 120+ second hangs waiting for write (OUT) events that never arrive.

## Prerequisites

- Docker with KVM support
- `sshpass` for automated SSH (used by winssh/winscp wrappers)
  ```bash
  sudo apt install sshpass  # Ubuntu/Debian
  ```

## Project Structure

```
glib-win-errors/
├── docker-compose.yml           # Windows 11 VM via dockurr/windows
├── winssh                       # SSH wrapper (requires sshpass)
├── winscp                       # SCP wrapper (requires sshpass)
├── generate-patch.sh            # Generate patch from glib-source changes
├── switch-patch.sh              # Switch between patch variants
├── rebuild-and-test.sh          # Main workflow: patch → build → test
├── oem/
│   └── install.bat              # Auto-runs on first boot (enables OpenSSH)
├── patches/                     # Patch files and test code
└── shared/
    ├── setup-windows.ps1        # Main setup script (run in Windows)
    ├── rebuild-glib.ps1         # Rebuild GLib with patches
    ├── test-with-pytest.ps1     # Run pytest test suite
    └── test_glib_with_pytest.py # Pytest version of tests
```

## Development Workflow

### 1. Start Windows VM
```bash
docker compose up -d
```

Access options:
- SSH: `./winssh` (after Windows finishes installing)
- Browser: http://localhost:8006
- RDP: `xfreerdp /v:localhost /u:docker /p:admin`

**Default credentials:** username `docker`, password `admin`

### 2. Setup Environment (First Time)

SSH into Windows and run setup:
```bash
./winssh
```

Then inside Windows PowerShell:
```powershell
cd C:\Users\Docker\Desktop\Shared
.\setup-windows.ps1
```

This installs:
- Python 3.13
- Visual Studio 2022 Build Tools (C++ compiler)
- MSYS2 (Unix tools)
- Git
- uv (Python package manager)
- gvsbuild (builds GTK/GLib from source)
- Full GTK3 + GLib + PyGObject stack

The shared folder is mounted at `C:\Users\Docker\Desktop\Shared`.

### 3. Test → Edit → Rebuild Cycle

**Recommended Workflow (from Linux host):**

```bash
# 1. Run tests to confirm bug
./run-windows-tests.sh

# 2. Copy GLib source for editing (first time only)
./sync-glib-source.sh to-shared

# 3. Edit the GLib source file
vim ./shared/glib-source/giowin32.c

# 4. Rebuild GLib with patches and test
./rebuild-and-test.sh

# Repeat steps 3-4 until all tests pass
```

The `rebuild-and-test.sh` script:
1. Generates a patch from `shared/glib-source/giowin32.c`
2. Deploys patch to Windows gvsbuild
3. Rebuilds GLib (~100-120s)
4. Runs pytest tests
5. Displays formatted results

**Alternative: Manual workflow inside Windows:**

```bash
# SSH into Windows
./winssh
```

Then in Windows PowerShell:
```powershell
# Run test to confirm bug
cd C:\Users\Docker\Desktop\Shared
.\test-with-pytest.ps1

# Edit GLib source directly (if not using shared/glib-source/)
# Location: C:\gtk-build\build\x64\release\glib-base\glib\giowin32.c

# Rebuild GLib
.\rebuild-glib.ps1

# Re-test
.\test-with-pytest.ps1
```

## Test Suite

The test suite (`shared/test_glib_with_pytest.py`) contains six tests:

| Test | Description | Linux | Windows (before fix) |
|------|-------------|-------|---------------------|
| 1 | Basic OUT event | ✅ Pass | ✅ Pass |
| 2 | OUT after re-registration | ✅ Pass | ❌ FAIL (hangs ~10s) |
| 3 | Rapid re-registration x10 | ✅ Pass | ❌ FAIL (stalls) |
| 4 | Basic IN event | ✅ Pass | ✅ Pass |
| 5 | IN after re-registration | ✅ Pass | ⚠️ May fail |
| 6 | Raw fd without IOChannel | ⏭️ Skip | ❌ Fail (expected) |

**Key insight:** Tests 1 and 4 pass, showing basic functionality works. Tests 2-3 fail, proving the bug is in re-registration.

## Target Files in GLib

- `glib/giowin32.c` - Windows socket IO implementation (PRIMARY TARGET)
- `glib/gmain.c` - Main event loop

## Known Issues

1. **Missing `WSAEventSelect` call** - Not called correctly on re-registration ([GitLab #214](https://gitlab.gnome.org/GNOME/glib/-/issues/214))
2. **Event state lost** - Between `source_remove` and `io_add_watch`
3. **OUT event delivery fails** - After re-registration cycle

## Related Context

- Full architectural analysis: `~/Projects/Deluge/deluge-repo/OPUS_CONTEXT_GTK_TWISTED_MIGRATION.md`
- Prior Twisted workaround attempt: `~/Projects/Deluge/twisted/.local/PR_DESCRIPTION.md`

## VM Details

- Image: dockurr/windows (Windows 11)
- Disk: 64 GB (actual usage ~50 GB after full build)
- RAM: 8 GB
- CPUs: 4 cores
- Requires: KVM support on host

## Debugging & Testing Best Practices

### Understanding the Bug

Before making changes:
1. **Run tests on Linux first** - Establish baseline behavior with `python shared/test_glib_socket_bug.py`
2. **Read the GLib source** - Focus on `giowin32.c`, understand the Windows socket implementation
3. **Check Windows-specific patterns** - Look for `#ifdef G_OS_WIN32`, `WSAEventSelect`, `WSAEnumNetworkEvents`
4. **Review the bug reports** - Read GitLab issues #214, #40, and Bugzilla 766396 for context

### Debugging Approach

1. **Add strategic debug output** - Use `g_debug()` or `g_print()` to trace execution flow
   - Monitor `source_remove` and `io_add_watch` calls
   - Track `WSAEventSelect` calls and their parameters
   - Log socket handle state transitions

2. **Isolate the problem** - Use the minimal test suite
   - Test 1 passes → basic functionality works
   - Test 2 fails → re-registration is broken
   - Focus debugging on the re-registration path

3. **Compare with Linux** - Check equivalent code in `gunixio.c` or similar
   - How does Linux handle re-registration?
   - What state is preserved/reset?

4. **Use Windows debugging tools**
   - Task Manager → Performance → see if the process is actually blocked
   - Process Explorer → check socket handles
   - Visual Studio debugger if needed (attach to Python process)

### Testing Strategy

1. **Test incrementally** - Don't fix everything at once
   - Make one small change
   - Rebuild: `uv run gvsbuild build --clean glib`
   - Run test suite
   - Verify tests 2 and 3 improve

2. **Don't break test 1** - Basic functionality must still work
   - If test 1 starts failing, your fix is too aggressive
   - The problem is in re-registration, not initial registration

3. **Test edge cases** - Once tests 2-3 pass
   - Run test multiple times to check for race conditions
   - Try rapid connect/disconnect cycles
   - Test with actual Twisted/Deluge if possible

4. **Validate on Linux** - Ensure your fix doesn't break Linux
   - After fixing Windows, run tests on Linux
   - GLib is cross-platform; Windows-only fixes should be `#ifdef G_OS_WIN32`

### Common Pitfalls to Avoid

- **Don't skip `--clean`** - Always rebuild with `--clean` flag, incremental builds can be stale
- **Don't add workarounds** - Fix the root cause in GLib, not symptoms in test code
- **Don't ignore test output** - Pay attention to which specific condition times out
- **Don't assume it's complex** - The fix might be as simple as one missing function call
- **Check GLib source version** - gvsbuild builds a specific GLib version (2.86.3), make sure you're editing the right code

### When You Have a Fix

1. **Document the change** - Add comments explaining WHY the fix is needed
2. **Create a patch** - Use `git diff` to capture your changes
3. **Test thoroughly** - All 6 tests, plus real-world usage if possible
4. **Prepare for upstream** - The fix should be submitted to GLib upstream via GitLab
5. **Consider gvsbuild patch** - Temporary patch for gvsbuild while waiting for upstream merge

## Helper Scripts Reference

### Linux Host Scripts

- `./winssh` - SSH into Windows container (wraps sshpass)
- `./winscp <src> <dst>` - Copy files to/from Windows (wraps sshpass)
- `./generate-patch.sh <name>` - Generate patch from glib-source/ submodule changes
- `./switch-patch.sh [variant]` - Switch between patch variants
  - No args: List available patches
  - With variant name: Switch active patch
  - `--rebuild`: Also rebuild after switching
- `./rebuild-and-test.sh [mode]` - Main workflow script
  - `all` (default) - Build and test
  - `test` - Test only
  - `build` - Build only
  - `debug` - Build and run debug script
  - `patch` - Deploy patch only

### Windows PowerShell Scripts

Located in `C:\Users\Docker\Desktop\Shared`:
- `setup-windows.ps1` - One-time environment setup
- `rebuild-glib.ps1` - Rebuild GLib with patches (called by rebuild-and-test.sh)
- `test-with-pytest.ps1` - Run pytest test suite with JSON report
- `add-patch.ps1` - Register patch in gvsbuild config

## Important Notes

- The `shared/` directory is mounted at `C:\Users\Docker\Desktop\Shared` in Windows
- OpenSSH Server is auto-enabled via `oem/install.bat` on first boot
- Windows installation persists in Docker volume `windows-data`
- GLib build artifacts: `C:\gtk-build\build\x64\release\glib-base\`
- gvsbuild repo: `C:\gtk-build\github\gvsbuild\`
- Patches directory: `C:\gtk-build\github\gvsbuild\gvsbuild\patches\glib-base\`
