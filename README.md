# GLib Windows Socket Event Delivery Bug Investigation

Minimal reproduction and fix development for GLib's broken socket event delivery on Windows, which prevents Twisted's GI/GTK reactor from working reliably.

## Prerequisites

- Docker with KVM support (for Windows VM)
- `sshpass` for automated SSH authentication
  ```bash
  # Install on Ubuntu/Debian
  sudo apt install sshpass

  # Install on macOS
  brew install hudochenkov/sshpass/sshpass
  ```

## Quick Start

**Bug confirmed!** Run automated tests:
```bash
./run-windows-tests.sh
```

Or rebuild GLib with your patches and test:
```bash
./rebuild-and-test.sh
```

📋 See [TESTING_SETUP.md](TESTING_SETUP.md) for complete testing documentation.

## The Problem

GLib's Windows socket implementation (`glib/giowin32.c`) fails to deliver socket events after `source_remove`/`io_add_watch` cycles. This causes:

- 120+ second hangs waiting for write (OUT) events that never arrive
- Twisted's GI reactor unusable on Windows (broken since Twisted 22.10+)
- Deluge GTK UI cannot function on Windows

### GLib Bugs

- [GitLab #214](https://gitlab.gnome.org/GNOME/glib/-/issues/214) - Missing `WSAEventSelect` call
- [GitLab #40](https://gitlab.gnome.org/GNOME/glib/-/issues/40) - Async IO stalls
- [Bugzilla 766396](https://bugzilla.gnome.org/show_bug.cgi?id=766396) - `io_add_watch` broken for sockets

### Prior Work

Twisted PR with three workarounds achieved 87% test pass rate (350/403), but the approach was deemed too many workarounds for upstream acceptance. See:
- `~/Projects/Deluge/twisted/.local/PR_DESCRIPTION.md`
- `~/Projects/Deluge/twisted/.local/PR_JUSTIFICATION.md`

## Strategy

Fix GLib itself and distribute via [gvsbuild](https://github.com/wingtk/gvsbuild) patches. This is faster than rewriting Deluge's Twisted usage and fixes the root cause for the entire GTK/Windows ecosystem.

## Test Suite

`shared/test_glib_socket_bug.py` - Six tests reproducing the GLib bugs:

| Test | Description | Expected (Linux) | Expected (Windows) |
|------|-------------|-------------------|---------------------|
| 1 | Basic OUT event | Pass | Pass |
| 2 | OUT after re-registration | Pass | **FAIL (hangs)** |
| 3 | Rapid re-registration x10 | Pass | **FAIL (stalls)** |
| 4 | Basic IN event | Pass | Pass |
| 5 | IN after re-registration | Pass | May fail |
| 6 | Raw fd without IOChannel | Skip | Fail (expected) |

Run on Linux to verify baseline:
```bash
python shared/test_glib_socket_bug.py
```

## Windows Development Environment

### Quick Start

```bash
# Start Windows VM (requires KVM)
docker compose up -d

# Access via browser
open http://localhost:8006

# Or via RDP
xfreerdp /v:localhost /u:docker /p:admin

# Or via SSH (after Windows finishes installing)
./winssh
```

**Default credentials:** username `docker`, password `admin`

### SSH/SCP Helper Scripts

For convenience, use these wrappers instead of typing the full SSH/SCP commands:

```bash
# SSH into Windows container
./winssh

# Run a command via SSH
./winssh "powershell -Command Get-Date"

# Copy file to Windows
./winscp myfile.txt docker@localhost:C:/Users/Docker/Desktop/Shared/

# Copy file from Windows
./winscp docker@localhost:C:/path/to/file.txt ./local/path/
```

These wrappers handle authentication and connection settings automatically.

**Note:** `winssh` and `winscp` require `sshpass` (see Prerequisites above).

To customize, add to [docker-compose.yml](docker-compose.yml):
```yaml
environment:
  USERNAME: "myuser"
  PASSWORD: "mypassword"
```

### Setup Inside Windows VM

The shared folder is mounted at `C:\Users\Docker\Desktop\Shared`.

SSH in and verify you have admin privileges:
```powershell
whoami /groups | Select-String "S-1-16-12288"
```

Run the setup script:
```powershell
cd C:\Users\Docker\Desktop\Shared
.\setup-windows.ps1
```

This installs:
- Visual Studio 2022 Build Tools
- MSYS2
- Git, uv (Python package manager)
- gvsbuild (builds GTK/GLib from source)

### Build and Test Cycle

After setup completes, iterate quickly with these scripts:

**Option 1: Full Build and Test (Recommended):**
```bash
# Rebuild GLib with your patches and run tests
./rebuild-and-test.sh          # Build and test (default)
./rebuild-and-test.sh test     # Test only (skip rebuild)
./rebuild-and-test.sh build    # Build only (skip tests)
./rebuild-and-test.sh debug    # Build and run debug script
./rebuild-and-test.sh patch    # Deploy patch only

# This will:
# 1. Generate patch from shared/glib-source/giowin32.c
# 2. Deploy patch to Windows gvsbuild
# 3. Rebuild GLib (~100-120s)
# 4. Run pytest tests with JSON report
# 5. Display formatted results
```

**Option 2: Test Only (No Rebuild):**
```bash
# Run tests on Windows and fetch results
./run-windows-tests.sh

# This will:
# 1. SSH into Windows VM
# 2. Run pytest tests with JSON report
# 3. Copy report back to Linux
# 4. Display formatted results
```

**Expected Results (Bug Present):**
```
✅ Test 1: Basic OUT event - PASSED
❌ Test 2: OUT after re-registration - FAILED (hangs ~10s)
❌ Test 3: Rapid re-registration - FAILED (stalls after 1 cycle)
```

**Option 3: Inside Windows (SSH or RDP):**
```powershell
# Run pytest version with detailed report
cd C:\Users\Docker\Desktop\Shared
.\test-with-pytest.ps1
```

**Option 4: Manual SSH Session:**
```bash
# Connect to Windows
./winssh

# Then run:
cd "C:\Users\Docker\Desktop\Shared"
.\test-with-pytest.ps1
```

### Fixing the Bug - Iteration Loop

**Quick Iteration (Recommended):**
```bash
# 1. Edit the GLib source file
vim ./shared/glib-source/giowin32.c

# 2. Rebuild and test in one command
./rebuild-and-test.sh

# That's it! Repeat until all tests pass.
```

**Manual Step-by-Step:**
```bash
# 1. Run tests to confirm bug
./run-windows-tests.sh

# 2. Copy GLib source for editing (first time only)
./sync-glib-source.sh to-shared

# 3. Edit the file (giowin32.c is the main target)
vim ./shared/glib-source/giowin32.c

# 4. Deploy patch and rebuild GLib
./rebuild-and-test.sh build

# 5. Test again
./rebuild-and-test.sh test

# Or combine steps 4-5:
./rebuild-and-test.sh

# Repeat steps 3-5 until all tests pass
```

## Target Files in GLib

- `glib/giowin32.c` - Windows socket IO implementation (primary target)
- `glib/gmain.c` - Main event loop

## Key Areas to Investigate

1. **`WSAEventSelect` handling** - Not called correctly on re-registration (bug #214)
2. **`source_remove`/`io_add_watch` cycle** - Event state lost between remove and re-add
3. **OUT event delivery** - Write-ready notification fails after re-registration

## Related Context

Full architectural analysis: `~/Projects/Deluge/deluge-repo/OPUS_CONTEXT_GTK_TWISTED_MIGRATION.md`
