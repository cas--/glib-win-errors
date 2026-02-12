# GLib Issue #214 - Complete Analysis

**Issue URL:** https://gitlab.gnome.org/GNOME/glib/-/issues/214
**Original Bugzilla:** https://bugzilla.gnome.org/show_bug.cgi?id=579061
**Status:** Open since 2009 (won't-fix by GLib team, but fixable)

---

## Original Bug Report (2009)

**Submitted by Marcus Brinkmann**

### Problem Description

The Windows implementation of `g_poll` is incomplete with respect to sockets. The issue is that `g_io_channel_win32_make_pollfd()` creates a Windows event object with `WSACreateEvent()` but never calls `WSAEventSelect()` to associate it with the socket.

### Minimal Reproduction Code

```c
int sockfd = socket(domain, type, proto);
connect(sockfd, &addr, sizeof addr);

GIOChannel *chan = g_io_channel_win32_new_sock(sockfd);
g_io_channel_set_encoding(chan, NULL, NULL);
g_io_channel_set_buffered(chan, FALSE);

g_io_channel_win32_make_pollfd(chan, G_IO_IN, &pollfd);
g_io_channel_win32_poll(&pollfd, 1, 100);  // This will never work!
```

### Current (Broken) Implementation

The call to `g_io_channel_win32_make_pollfd()` translates to:

```c
case G_IO_WIN32_SOCKET:
    fd->fd = (gintptr) WSACreateEvent();  // Creates event
    break;                                 // But never associates it!
```

**What's missing:** A call to `WSAEventSelect()` to connect the socket to the event object.

---

## Comment Thread Analysis

### Patch Submitted (April 2009)

**Patch 132706** - "fix for w32 g_poll on sockets": `01-socket.patch`

**Download:** https://gitlab.gnome.org/-/project/658/uploads/91cfdf639498890dfd28ece7c137e5bd/01-socket.patch

Marcus Brinkmann:
> "The patch not only fixes the bug, but also uses WSA_INVALID_EVENT instead of the hard coded value 0 where it makes sense."

### Tor Lillqvist's Response (May 2009)

> "Looks fine, except that calling g_error() when some WinSock API call fails is too harsh surely."

**Status:** Almost accepted! The only issue was error handling being too aggressive (calling `g_error()` which terminates the program).

**This means:** The technical fix was correct, just needed softer error handling.

### Marc-André Lureau (January 2011)

Working on spice-gtk Windows port, had the same problem:

> "I wonder if that patch would fix the problem I had when porting spice-gtk to windows. I have currently a ugly workaround, that seem to work"

His workaround: [spice-channel.c line 1161](http://gitorious.org/spice-gtk/spice-gtk/blobs/359a49ff3925a286edeb9b9ea156bb3b203ece04/gtk/spice-channel.c#line1161)

### LRN's Analysis (July 2018) - CRITICAL

> "I suspect that it's woefully **incomplete** (it does `WSAEventSelect()`, but **does not do the rest of the stuff, such as `WSAEnumNetworkEvents()`**). I'm not even sure whether it _should_ be doing that."

**Key insight:** Just calling `WSAEventSelect()` isn't enough! You also need:
1. `WSAEventSelect()` - Associate socket with event
2. `WSAEnumNetworkEvents()` - Query which network events occurred (and auto-reset event)

**Reference:** [gtk-devel-list discussion](https://www.mail-archive.com/gtk-devel-list@gnome.org/msg18571.html)

### Philip Withnall (July 2018) - Maintainer Position

> "Right, so there's already a workaround in the shape of using a `GSource` + `GMainContext`. Looks like `GSocket` also supports doing this properly. So fixing this bug is **pretty low priority**."

**Translation:** GLib team considers this won't-fix because:
- Modern GLib has `GSocket` which works correctly
- Workarounds exist for `GIOChannel`
- Low priority to fix legacy API

---

## What This Means for Your Fix

### 1. The Patch Exists But Was Never Merged

**Why it wasn't merged:**
- 2009: Error handling too harsh
- 2018: Considered incomplete (missing `WSAEnumNetworkEvents()`)
- 2018: Low priority due to `GSocket` alternative

### 2. Your Fix Needs TWO Steps

From LRN's comment, a complete fix requires:

**Step A: Call `WSAEventSelect()`**
```c
// In g_io_channel_win32_make_pollfd or watch creation:
WSAEventSelect(channel->fd, event_handle, FD_READ | FD_WRITE | FD_CLOSE);
```

**Step B: Call `WSAEnumNetworkEvents()` after event fires**
```c
// In g_io_win32_check or similar:
WSANETWORKEVENTS network_events;
WSAEnumNetworkEvents(channel->fd, event_handle, &network_events);
// This queries which events occurred AND auto-resets the event
```

### 3. Why `WSAEnumNetworkEvents()` Is Critical

From Windows documentation:

> "The `WSAEnumNetworkEvents` function is used to discover which network events occurred for the indicated socket since the last call to this function."
>
> "Calling `WSAEnumNetworkEvents` with the lphNetworkEvents parameter will reset the event associated with the socket."

**This is the missing piece!**

When you call `WSAEventSelect()`, Windows signals the event. But:
- The event stays signaled until you call `WSAEnumNetworkEvents()`
- You need `WSAEnumNetworkEvents()` to know WHICH events occurred (read/write/close)
- It also resets the event so it can be signaled again

Without `WSAEnumNetworkEvents()`:
- Event signals once, never resets
- You never know which specific events occurred
- Subsequent events are lost

### 4. Where to Add `WSAEnumNetworkEvents()`

Based on `giowin32.c` structure:

**Option A: In `g_io_win32_check()`**
```c
static gboolean
g_io_win32_check (GSource *source)
{
  // ... existing code ...

  if (watch->pollfd.revents) {
    WSANETWORKEVENTS network_events;
    if (WSAEnumNetworkEvents(channel->fd,
                             (HANDLE)watch->pollfd.fd,
                             &network_events) == 0) {
      // Translate network_events.lNetworkEvents to GIOCondition
      // Update watch->pollfd.revents accordingly
    }
  }

  // ... rest of check logic ...
}
```

**Option B: In `g_io_win32_prepare()` or dedicated helper**

---

## Updated Fix Strategy

### Phase 1: Add Missing `WSAEventSelect()` (Issue #214)

In `g_io_channel_win32_make_pollfd()` or watch creation:
```c
case G_IO_WIN32_SOCKET:
    fd->fd = (gintptr) WSACreateEvent();

    // NEW: Associate socket with event
    if (WSAEventSelect(channel->fd, (HANDLE)fd->fd,
                       FD_READ | FD_WRITE | FD_CLOSE) == SOCKET_ERROR) {
        // Handle error (but don't call g_error()!)
        g_warning("WSAEventSelect failed: %d", WSAGetLastError());
    }
    break;
```

### Phase 2: Add `WSAEnumNetworkEvents()` (LRN's insight)

In `g_io_win32_check()`:
```c
WSANETWORKEVENTS network_events;
if (WSAEnumNetworkEvents(channel->fd,
                         (HANDLE)watch->pollfd.fd,
                         &network_events) == 0) {
    // Map network_events.lNetworkEvents to GIOCondition flags
    GIOCondition condition = 0;
    if (network_events.lNetworkEvents & FD_READ)
        condition |= G_IO_IN;
    if (network_events.lNetworkEvents & FD_WRITE)
        condition |= G_IO_OUT;
    if (network_events.lNetworkEvents & FD_CLOSE)
        condition |= G_IO_HUP;
    // ... etc
}
```

### Phase 3: Fix Re-registration (Issue #40)

Apply Kenneth Haley's patches as documented in `PATCHES_TO_TRY.md`.

---

## Why Twisted's Workaround Was Necessary

Twisted uses the legacy `GIOChannel` API (via PyGObject), not the modern `GSocket` API. The `callLater(0)` workaround bypasses the broken event delivery entirely.

**Your fix will:**
1. Fix `GIOChannel` properly (not just workaround)
2. Benefit entire GTK/Windows ecosystem
3. Allow Twisted to remove workarounds
4. Make Deluge work on Windows again

---

## Testing Requirements

After implementing the fix:

1. **Verify `WSAEventSelect()` is called** (add logging)
2. **Verify `WSAEnumNetworkEvents()` is called** (add logging)
3. **Check event reset behavior** (should reset after `WSAEnumNetworkEvents()`)
4. **Run all 6 tests** - should pass without busy-waiting
5. **Monitor CPU usage** - should be <1% when idle

---

## Reference Links

- **Marcus's patch:** `01-socket.patch` (need to download from GitLab)
- **LRN's discussion:** https://www.mail-archive.com/gtk-devel-list@gnome.org/msg18571.html
- **Marc-André's workaround:** http://gitorious.org/spice-gtk/spice-gtk/blobs/359a49ff3925a286edeb9b9ea156bb3b203ece04/gtk/spice-channel.c#line1161

---

## Bottom Line

**The fix requires:**
1. ✅ Add `WSAEventSelect()` call (Issue #214 patch)
2. ⚠️ Add `WSAEnumNetworkEvents()` call (missing from original patch!)
3. ✅ Fix re-registration logic (Issue #40 patches)
4. ✅ Use `g_warning()` instead of `g_error()` for errors

**This is more complex than the original patches suggested**, but now you know the complete solution.
