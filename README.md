# GLib Windows Socket Event Delivery - FIXED

**Status: Fix verified and working!** All tests passing.

Minimal reproduction and fix for GLib's broken socket event delivery on Windows, which prevented Twisted's GI/GTK reactor from working reliably.

## Quick Start

**Test the fix:**

```bash
./glib-build-test.sh    # Build GLib with patch and run tests
```

**Expected results:**

```
[PASS] test_01_basic_out_event (0.01s)
[PASS] test_02_reregistration_out_event (0.01s)
[PASS] test_03_rapid_reregistration (0.01s)
```

## Prerequisites

- Docker with KVM support (for Windows VM)
- `sshpass` for automated SSH authentication

  ```bash
  # Ubuntu/Debian
  sudo apt install sshpass

  # macOS
  brew install hudochenkov/sshpass/sshpass
  ```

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

A Twisted PR with three workarounds achieved 87% test pass rate (350/403), but the approach papered over the root cause with hacky workarounds rather than fixing the underlying GLib bug.

## Strategy

Fix GLib itself and distribute via [gvsbuild](https://github.com/wingtk/gvsbuild) patches. This is faster than rewriting Deluge's Twisted usage and fixes the root cause for the entire GTK/Windows ecosystem.

## The Fix

**Root cause:** `giowin32.c` cached `event_mask` across watch removal/re-registration, causing `WSAEventSelect()` to be skipped for new watches on the same socket.

**Solution:** Reset `event_mask` in two places:

1. `g_io_win32_sock_create_watch()` - Force fresh WSAEventSelect for new watches
2. `g_io_win32_finalize()` - Clean state on channel close

See [docs/socket-reregistration-fix.md](docs/socket-reregistration-fix.md) for technical details.

## Test Suite

`shared/tests/test_glib_with_pytest.py` - Three tests validating the fix:

| Test                             | Description                                | Status |
| -------------------------------- | ------------------------------------------ | ------ |
| test_01_basic_out_event          | Basic write-ready event                    | ✓ PASS |
| test_02_reregistration_out_event | OUT event after source_remove/io_add_watch | ✓ PASS |
| test_03_rapid_reregistration     | 10 rapid re-registration cycles            | ✓ PASS |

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

**Development workflow:**

```bash
# 1. Edit the source (GLib is a git subtree)
vim shared/glib-source/glib/giowin32.c

# 2. Build and test in one command
./glib-build-test.sh

# The script will:
#   - Generate patch from git diff
#   - Deploy to Windows gvsbuild
#   - Rebuild GLib (~3-4 minutes)
#   - Run tests and show results
```

**Test modes:**

```bash
./glib-build-test.sh        # Full: build + test (default)
./glib-build-test.sh test   # Test only (skip build)
./glib-build-test.sh build  # Build only (skip test)
```

**Manual testing (inside Windows VM):**

```bash
./winssh    # SSH into Windows

# Then run:
cd C:\Users\Docker\Desktop\Shared
powershell -File scripts\test-glib.ps1
```

### Working with the Subtree

GLib source is tracked as a git subtree at `shared/glib-source/`:

```bash
# Make changes to giowin32.c
vim shared/glib-source/glib/giowin32.c

# View your changes
git diff shared/glib-source/glib/giowin32.c

# Commit your changes
git add shared/glib-source
git commit -m "Update socket reregistration fix"

# Create variant branches
git checkout -b glib-socket-fix-debug
# Add debug logging, commit, test with ./glib-build-test.sh
```

See [docs/patch-workflow.md](docs/patch-workflow.md) for branching strategies and advanced workflows.

## Repository Structure

```
├── glib-build-test.sh          # Main workflow script
├── test-twisted.sh             # Test Twisted GI reactor
├── shared/
│   ├── glib-source/            # Git subtree: GLib 2.86.3
│   │   └── glib/giowin32.c     # Fixed file
│   ├── twisted-source/         # Git subtree: Twisted trunk
│   ├── scripts/                # Windows PowerShell scripts
│   │   ├── apply-glib-patch.ps1
│   │   ├── rebuild-glib.ps1
│   │   └── test-glib.ps1
│   ├── tests/                  # Test suite
│   │   └── test_glib_with_pytest.py
│   └── patches/                # Generated patches (gitignored)
└── docs/
    ├── socket-reregistration-fix.md
    ├── analysis/               # Deep-dive bug analysis
    └── archived/               # Historical docs
```

## Further Reading

- [docs/socket-reregistration-fix.md](docs/socket-reregistration-fix.md) - Fix documentation
- [docs/patch-workflow.md](docs/patch-workflow.md) - Subtree workflow and branching
- [docs/next-steps.md](docs/next-steps.md) - Open investigations and future work
- [docs/analysis/](docs/analysis/) - Deep-dive analysis of GLib issues #40 and #214
