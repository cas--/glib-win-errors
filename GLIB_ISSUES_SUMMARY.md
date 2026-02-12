# GitLab Issues Summary - Technical Details

## Issue #214: "g_poll does not work on win32 sockets"

**Created:** 15 Apr 2009
**Status:** OPEN (17+ years!)

### Root Cause

From the issue description:

> What is missing here is a **call to WSAEventSelect to make a connection between the socket and the event object**. Because this event needs to be destroyed when it is no longer used, it makes sense to add the event to the channel object as well (and destroy it in the channel's destructor).

### The Bug

In `g_io_channel_win32_make_pollfd`, line 2163-2165:

```c
2163    case G_IO_WIN32_SOCKET:
2164      fd->fd = (gintptr) WSACreateEvent ();
2165      break;
```

**Problem:** Creates the event object but **never calls `WSAEventSelect()`** to associate the socket with the event!

Without `WSAEventSelect()`, Windows doesn't know to signal the event when socket activity occurs.

---

## Issue #40: "g_io_channel async socket io stalls"

**Created:** 14 Feb 2006
**Status:** OPEN (20+ years!)

### Root Cause (from Kenneth Haley)

**Problem in `g_io_win32_prepare`:**

```c
if (WSAEventSelect (channel->fd, (HANDLE) watch->pollfd.fd,
                    event_mask) == SOCKET_ERROR)
    ;  /* What? */
channel->event_mask = event_mask;
```

**The bug:** `channel->event_mask = event_mask` is set **even when WSAEventSelect fails**!

This means:
1. First call: `WSAEventSelect()` succeeds, sets `channel->event_mask`
2. Later call with same mask: Skips `WSAEventSelect()` because `channel->event_mask == event_mask`
3. But socket state may have changed (e.g., after `source_remove()`)
4. **Events are never re-registered**

### Proposed Fix (from Kenneth Haley)

```c
if (WSAEventSelect (channel->fd, (HANDLE) watch->pollfd.fd,
                    event_mask) != SOCKET_ERROR)
    channel->event_mask = event_mask;
else if (channel->debug)
    g_print ("g_io_win32_prepare: WSAEventSelect(%d, %#x, {%s}) failed\n",
             channel->fd, watch->pollfd.fd,
             event_mask_to_string (event_mask));
```

**Key change:** Only update `channel->event_mask` on SUCCESS, not failure.

This forces retry if `WSAEventSelect()` fails or needs to be re-called.

### Additional Bug in `g_io_win32_prepare`

From Kenneth Haley:

> I just noticed a small bug that prevents g_io_win32_prepare from returning true in most cases. The last few lines should be:

```c
gboolean ret = (watch->condition & buffer_condition) != 0;
ret |= channel->has_been_closed && (watch->condition & G_IO_HUP);
return ret;
```

### Patch Status

**Tor Lillqvist (GLib maintainer) response:**

> I could commit the patch, but on the other hand, a program with logic like the sample program is flawed as it doesn't work properly on the "reference platform" ;)

Then later:

> I get a nasty busy-wait effect: the io_func() is called repeatedly lots of times only to immediately get a G_IO_STATUS_AGAIN when it tries to read. Thus I think that **I'll let giowin32.c be as is**...

**Result:** Patch was NEVER committed. Bugs remain unfixed since 2006/2009.

---

## Key Functions to Target

### 1. `g_io_win32_prepare`
Location: `giowin32.c`

**Current buggy logic:**
```c
// Always sets event_mask even on failure:
WSAEventSelect(...);
channel->event_mask = event_mask;  // BUG!
```

**Fixed logic:**
```c
// Only set event_mask on success:
if (WSAEventSelect(...) != SOCKET_ERROR)
    channel->event_mask = event_mask;
```

### 2. `g_io_channel_win32_make_pollfd`
Location: `giowin32.c`, around line 2163

**Current code:**
```c
case G_IO_WIN32_SOCKET:
    fd->fd = (gintptr) WSACreateEvent();
    break;
```

**Missing:** The `WSAEventSelect()` call to associate socket with event.

### 3. `g_io_win32_check`
Location: `giowin32.c`

Kenneth Haley mentioned: "The event is being reset even if there is still data in the channels buffer"

---

## Why Twisted's Workaround Was Needed

Twisted's `callLater(0)` flush after `addWriter()` worked because:
- It bypasses GLib's event delivery entirely
- Forces immediate write attempt via timeout callback
- Works around the missing `WSAEventSelect()` re-registration

But it's a **symptom fix**, not a root cause fix.

---

## The Fix Strategy

Based on the GitLab issues, the fix involves:

### Minimal Fix (Issue #40 patch)
1. Change `g_io_win32_prepare` to only set `channel->event_mask` on success
2. Add error logging when `WSAEventSelect()` fails
3. Fix the return value logic in `g_io_win32_prepare`

### Complete Fix (Issue #214)
4. Ensure `WSAEventSelect()` is called when creating watches
5. Ensure socket-event association persists across watch lifecycle
6. May need to call `WSAEventSelect(socket, NULL, 0)` during cleanup

---

## Testing Strategy

1. **Reproduce bug** with `test_glib_socket_bug.py` - Test 2 should hang
2. **Add logging** to confirm `WSAEventSelect()` behavior
3. **Apply Issue #40 patch** first (minimal change)
4. **Test** - Does Test 2 now pass?
5. **If still broken**, investigate Issue #214 (missing initial `WSAEventSelect()`)
6. **Iterate** until all 6 tests pass

---

## Historical Context

- **2006**: Issue #40 filed, patch proposed
- **2009**: Issue #214 filed
- **2010**: Tor Lillqvist declined to merge patch due to "busy-wait" concern
- **2015**: Twisted removed GI reactor Windows support
- **2022**: Twisted 22.10+ broke GI reactor completely
- **2024**: Deluge pinned to `twisted<23` as workaround
- **2025**: Still unfixed in GLib 2.86.3

The bugs have been **known for 20 years** but never fixed due to maintainer concerns about edge cases.

**Our approach:** Fix it properly, test thoroughly, submit patch with comprehensive test suite.
