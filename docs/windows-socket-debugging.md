# Windows Socket Debugging Guide

Guide for debugging GLib socket issues on Windows, based on the socket re-registration bug fix.

## Case Study: Socket Re-registration Bug

**Symptom**: After `source_remove()` + `io_add_watch()` cycle, OUT events never fire on Windows.

**Root Cause**: Missing `WSAEventSelect()` call in `giowin32.c` - socket lost event association on watch re-registration.

## What Happens

```python
# Normal flow (works first time):
client_socket = socket.socket()
channel = GLib.IOChannel.win32_new_socket(client_socket.fileno())
watch_id = GLib.io_add_watch(channel, GLib.IO_OUT, callback)
# → Callback fires immediately (socket is writable)

# Re-registration flow (BROKEN):
GLib.source_remove(watch_id)  # Remove watch
watch_id = GLib.io_add_watch(channel, GLib.IO_OUT, callback)
# → Callback NEVER fires (event state lost)
```

## Historical Context: Prior Workarounds (Twisted PR)

Three workarounds achieved 87% test pass rate but deemed "too many workarounds":

1. **Immediate flush**: `callLater(0)` after `addWriter()` to bypass GLib event delivery
2. **Safety-net poll**: 200ms timer using `select()` to catch stalled events
3. **IOChannel wrapping**: Required but insufficient alone

These worked but fixed symptoms, not root cause.

## What to Look For in giowin32.c

### 1. WSAEventSelect Call Missing

**Windows socket event model**:

```c
// Must call WSAEventSelect to associate socket with event object
WSAEventSelect(socket, event_handle, FD_WRITE | FD_READ);
```

**What's broken**: After `source_remove()`, the socket loses its event association. When `io_add_watch()` re-registers, `WSAEventSelect()` isn't called again.

**Where to look**:

- `g_io_win32_create_watch()` - Watch creation
- `g_io_win32_finalize()` - Watch cleanup
- `g_io_win32_prepare()` / `g_io_win32_check()` - Event checking

### 2. Event State Management

**Hypothesis**: The bug is in watch lifecycle management:

```c
// Suspected flow:
1. io_add_watch() creates watch, calls WSAEventSelect() ✓
2. source_remove() destroys watch, but doesn't reset socket state
3. io_add_watch() creates new watch, assumes socket already configured ✗
4. WSAEventSelect() never called again → events never fire
```

**What to verify**:

- Does `source_remove()` call `WSAEventSelect(socket, NULL, 0)` to reset?
- Does new watch creation check if socket needs re-initialization?
- Is there cached state that persists across watch removal?

### 3. File Locations

```
C:\gtk-build\build\x64\release\glib-2.86.3\
├── glib\
│   ├── giowin32.c         ← PRIMARY TARGET (Windows socket impl)
│   ├── gmain.c            ← Event loop (may need inspection)
│   └── gwin32.h           ← Windows-specific headers
```

## Debugging Approach

### Phase 1: Reproduce and Confirm

1. Run `powershell -File scripts\test-glib.ps1` to reproduce issue
2. Check which tests fail or timeout
3. Identify patterns in failures

### Phase 2: Add Instrumentation

Add logging to `giowin32.c`:

```c
// In g_io_win32_create_watch():
g_print("DEBUG: Creating watch for socket %d, events=%d\n", channel->fd, condition);

// In g_io_win32_finalize():
g_print("DEBUG: Finalizing watch for socket %d\n", channel->fd);

// After WSAEventSelect() calls:
g_print("DEBUG: WSAEventSelect(%d, events=%lx) returned %d\n",
        socket, events, result);
```

Rebuild and test to see:

- Is `WSAEventSelect()` called on first registration? ✓
- Is `WSAEventSelect()` called on re-registration? ✗ (expected)

### Phase 3: Fix Implementation

Based on GitLab #214, the fix likely involves:

```c
// Ensure WSAEventSelect is called on every watch creation:
if (channel->event == NULL) {
    // Create new event...
}
// ALWAYS call WSAEventSelect, even if event exists:
WSAEventSelect(channel->fd, channel->event, event_mask);
```

Or ensure cleanup resets socket state:

```c
// In finalize/cleanup:
WSAEventSelect(channel->fd, NULL, 0);  // Reset socket to blocking mode
```

### Phase 4: Test and Iterate

1. `powershell -File scripts\rebuild-glib.ps1` (~3-4 min)
2. `powershell -File scripts\test-glib.ps1` (~30 sec)
3. Check test results
4. Iterate until all tests pass
5. Test with Twisted: `powershell -File scripts\test-twisted.ps1`

## Key Windows API Concepts

### WSAEventSelect()

- Associates socket with event object
- **Must be called** whenever you want to wait on socket events
- Puts socket in non-blocking mode
- Events: `FD_READ`, `FD_WRITE`, `FD_CLOSE`, `FD_ACCEPT`, `FD_CONNECT`

### Event Model

```c
HANDLE event = WSACreateEvent();                    // Create event
WSAEventSelect(socket, event, FD_READ | FD_WRITE); // Associate
WaitForMultipleObjects(..., event, ...);           // Wait
WSAEnumNetworkEvents(socket, event, &events);      // Get events
```

**Critical**: If `WSAEventSelect()` isn't called after socket state changes, Windows won't signal the event object.

## References

- **GLib Issues:**
  - GitLab #214: https://gitlab.gnome.org/GNOME/glib/-/issues/214
  - GitLab #40: https://gitlab.gnome.org/GNOME/glib/-/issues/40
  - Bugzilla 766396: https://bugzilla.gnome.org/show_bug.cgi?id=766396
- **Windows API:**
  - WSAEventSelect: https://learn.microsoft.com/en-us/windows/win32/api/winsock2/nf-winsock2-wsaeventselect
  - WSAEnumNetworkEvents: https://learn.microsoft.com/en-us/windows/win32/api/winsock2/nf-winsock2-wsaenumnetworkevents
- **Project Docs:**
  - Fix details: [socket-reregistration-fix.md](socket-reregistration-fix.md)
  - Analysis: [analysis/glib-issue-40-analysis.md](analysis/glib-issue-40-analysis.md)
