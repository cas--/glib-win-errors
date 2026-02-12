# GLib Windows Socket Event Delivery Bug Investigation

Minimal reproduction and fix development for GLib's broken socket event delivery on Windows, which prevents Twisted's GI/GTK reactor from working reliably.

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
ssh -o PubkeyAuthentication=no docker@localhost -p 2222
# Password: admin
```

**Default credentials:** username `docker`, password `admin`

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

```powershell
# 1. Run test to confirm bug
cd C:\Users\Docker\Desktop\Shared
.\test-bug.ps1

# 2. Edit GLib source (the bug is in giowin32.c):
# C:\gtk-build\build\x64\release\glib-2.86.3\glib\giowin32.c

# 3. Rebuild GLib (~2-5 minutes)
.\rebuild-glib.ps1

# 4. Test again
.\test-bug.ps1

# Repeat steps 2-4 until bug is fixed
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
