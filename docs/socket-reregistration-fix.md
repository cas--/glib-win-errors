# Fix socket watch re-registration on Win32

**File:** `glib/giowin32.c`
**Issues:** [#214](https://gitlab.gnome.org/GNOME/glib/-/issues/214), [#40](https://gitlab.gnome.org/GNOME/glib/-/issues/40)
**GLib version:** 2.86.3

## Problem

After `g_source_remove()` + `g_io_add_watch()` on a Win32 socket, write events
(`G_IO_OUT`) stop firing. The socket appears permanently non-writable.

This affects any code that re-registers IO watches on the same socket, including
event-driven frameworks like Twisted (via PyGObject) which create a new
`GIOChannel` per watch cycle.

## Root cause

`WSAEventSelect` with `FD_WRITE` is **edge-triggered** on Windows. It only fires
on state transitions:
- When a connection completes (`FD_CONNECT`)
- After recovering from `WSAEWOULDBLOCK`

For an already-connected, writable socket, `FD_WRITE` never fires again. GLib
works around this with the `ever_writable` flag and a manual `WSASetEvent` call
in `prepare()`, but this breaks when a new `GIOChannel` is created for the same
socket because:

1. The new channel starts with `ever_writable = FALSE`
2. A new event handle is allocated via `WSACreateEvent()`
3. `WSAEventSelect` may not be called if the cached `event_mask` matches
4. The `WSASetEvent` fallback was gated on `ever_writable`, so it didn't fire

## Changes

### 1. `g_io_win32_sock_create_watch()` — Reset cached event mask

```c
win32_channel->event_mask = 0;
```

Forces `prepare()` to always call `WSAEventSelect` when a new watch is created,
even if the requested events haven't changed. Without this, the mask comparison
short-circuits and the new event handle is never associated with the socket.

### 2. `g_io_win32_prepare()` — Fix WSAEventSelect error handling

```c
// Before: always cached the mask, even on failure
if (WSAEventSelect (...) == SOCKET_ERROR) { ... }
channel->event_mask = event_mask;

// After: only cache on success
if (WSAEventSelect (...) != SOCKET_ERROR)
    channel->event_mask = event_mask;
```

Ensures `WSAEventSelect` is retried on the next `prepare()` cycle if it fails.

### 3. `g_io_win32_prepare()` — Remove `ever_writable` guard on WSASetEvent

```c
// Before:
if ((event_mask & FD_WRITE) && channel->ever_writable && !channel->write_would_have_blocked)

// After:
if ((event_mask & FD_WRITE) && !channel->write_would_have_blocked)
```

For a new channel on an already-connected socket, `ever_writable` is `FALSE` and
`FD_WRITE` will never fire. The manual `WSASetEvent` must be called regardless
so the main loop can detect writability.

### 4. `g_io_win32_check()` — Handle manually-set events

```c
else if (watch->pollfd.revents != 0 &&
         events.lNetworkEvents == 0 &&
         (channel->event_mask & FD_WRITE) &&
         !channel->ever_writable)
{
    channel->ever_writable = TRUE;
    ResetEvent ((HANDLE) watch->pollfd.fd);
}
```

When `WSASetEvent` was called manually in `prepare()`, `WSAEnumNetworkEvents`
returns 0 (no real network event occurred). Without this handler, the event stays
set and the main loop busy-loops. This detects the manual signal, marks the
socket as writable, and resets the event.

### 5. `g_io_win32_finalize()` — Reset event mask on watch destruction

```c
case G_IO_WIN32_SOCKET:
    channel->event_mask = 0;
```

Belt-and-suspenders: clears the cached mask when a socket watch is destroyed.

## Test

Included: `test-socket-reregistration.c` (GTest, Win32-only)

- `/socket/watch/basic-out-event` — Baseline: single watch on connected socket
- `/socket/watch/reregistration` — **The bug:** new IOChannel after first watch completes
- `/socket/watch/rapid-reregistration` — 10 cycles of new-channel re-registration
- `/socket/watch/reregistration-same-channel` — Same channel reused across cycles

Without patch: test 2 hangs (3s timeout).
With patch: all 4 pass instantly.

## Historical context

This bug was first reported in 2006 (issue #40) and again in 2009 (issue #214).
Patches were proposed by Kenneth Haley (2006) and Marcus Brinkmann (2009) but
never merged because of busy-wait concerns. This fix addresses the busy-wait
issue (change 4 above) by properly handling manually-set events in `check()`.
