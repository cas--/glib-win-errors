# Agent Context: GLib Windows Socket Bug Investigation

## Project Purpose

Minimal reproduction and fix development for GLib's broken socket event delivery on Windows. This affects Twisted's GI/GTK reactor and prevents Deluge GTK UI from working on Windows.

## Key Problem

GLib's `giowin32.c` fails to deliver socket events after `source_remove`/`io_add_watch` cycles, causing 120+ second hangs waiting for write (OUT) events that never arrive.

## Project Structure

```
glib-win-errors/
├── docker-compose.yml        # Windows 11 VM via dockurr/windows
├── oem/
│   └── install.bat           # Auto-runs on first boot (enables OpenSSH)
└── shared/
    ├── setup-windows.ps1     # Main setup script (run manually in admin PowerShell)
    └── test_glib_socket_bug.py  # Six tests reproducing the bug
```

## Development Workflow

### 1. Start Windows VM
```bash
docker compose up -d
```

Access options:
- SSH: `ssh user@localhost -p 2222` (after Windows finishes installing)
- Browser: http://localhost:8006
- RDP: `xfreerdp /v:localhost:3389 /u:user`

### 2. Setup Environment (First Time)

Inside Windows (admin PowerShell):
```powershell
Z:\shared\setup-windows.ps1
```

This installs:
- Python 3.13
- Visual Studio 2022 Build Tools (C++ compiler)
- MSYS2 (Unix tools)
- Git
- uv (Python package manager)
- gvsbuild (builds GTK/GLib from source)
- Full GTK3 + GLib + PyGObject stack

### 3. Test → Edit → Rebuild Cycle

```powershell
# Run test to confirm bug
python Z:\shared\test_glib_socket_bug.py

# Edit GLib source
# Location: C:\gtk-build\build\x64\release\glib-2.86.3\glib\giowin32.c

# Rebuild GLib
cd C:\gtk-build\github\gvsbuild
uv run gvsbuild build --clean glib

# Re-test
python Z:\shared\test_glib_socket_bug.py
```

## Test Suite

`shared/test_glib_socket_bug.py` contains six tests:
1. Basic OUT event (passes everywhere)
2. OUT after re-registration (FAILS on Windows - this is the bug)
3. Rapid re-registration x10 (FAILS on Windows)
4. Basic IN event (passes everywhere)
5. IN after re-registration (may fail on Windows)
6. Raw fd without IOChannel (fails on Windows, expected)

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

## Important Notes

- The `shared/` directory is mounted as `Z:` in Windows
- OpenSSH Server is auto-enabled via `oem/install.bat` on first boot
- Windows installation persists in Docker volume `windows-data`
- GLib build artifacts: `C:\gtk-build\`
- gvsbuild repo: `C:\gtk-build\github\gvsbuild\`
