# Patches to Try - Based on GitLab Issues

## Status: FIX FOUND AND VERIFIED

All 3 tests pass (0.17s). The fix combines ideas from Patches 1 and 5 below with a new insight about `FD_WRITE` being edge-triggered. See TESTING_SETUP.md for the full fix description.

## Background

These patches were proposed in 2006/2009 but **never merged** because:
- Tor Lillqvist (GLib maintainer) said: "I get a nasty busy-wait effect... Thus I think that I'll let giowin32.c be as is"
- The test program had issues on Linux too
- Concerns about edge cases

**Our advantage:** We have a comprehensive test suite that can prove these patches work without busy-waiting.

---

## Patch 1: Fix WSAEventSelect Failure Handling (Issue #40) - APPLIED

### Location: `giowin32.c`, `g_io_win32_prepare()`

### Current Buggy Code:
```c
if (WSAEventSelect (channel->fd, (HANDLE) watch->pollfd.fd,
                    event_mask) == SOCKET_ERROR)
    ;  /* What? */
channel->event_mask = event_mask;  // BUG: Sets even on failure!
```

### Fixed Code (Kenneth Haley's patch):
```c
if (WSAEventSelect (channel->fd, (HANDLE) watch->pollfd.fd,
                    event_mask) != SOCKET_ERROR)
    channel->event_mask = event_mask;  // Only set on success
else if (channel->debug)
    g_print ("g_io_win32_prepare: WSAEventSelect(%d, %#x, {%s}) failed\n",
             channel->fd, watch->pollfd.fd,
             event_mask_to_string (event_mask));
```

**Status:** Applied as part of the fix. This alone wasn't sufficient - also needed the `event_mask = 0` reset in `create_watch()` to force re-calling WSAEventSelect.

---

## Patch 2: Fix Prepare Return Value Logic (Issue #40)

### Location: `giowin32.c`, `g_io_win32_prepare()`

### Current Buggy Code:
```c
// Returns true only if buffer matches ALL conditions:
return (buffer_condition & watch->condition) == watch->condition;
```

**Problem:** `buffer_condition` is limited to `G_IO_IN | G_IO_OUT`, but `watch->condition` can include `G_IO_HUP | G_IO_ERR`. The comparison can NEVER be true if watching for HUP/ERR.

### Fixed Code (Kenneth Haley's suggestion):
```c
gboolean ret = (watch->condition & buffer_condition) != 0;
ret |= channel->has_been_closed && (watch->condition & G_IO_HUP);
return ret;
```

**Why this matters:** `prepare()` returns true when data is ready in the buffer, allowing poll to return immediately without waiting.

---

## Patch 3: Don't Reset Event When Buffer Has Data (Issue #40)

### Location: `giowin32.c`, `g_io_win32_check()`

### Problem Description (Kenneth Haley):
> "The event is being reset even if there is still data in the channels buffer"

**Scenario that causes the hang:**
1. Packet arrives with 3 lines
2. `check()` called: `revents != 0`, `net != 0`
3. Callback reads all data into buffer, extracts 1 line
4. `check()` called again: `revents != 0`, `net == 0` → **resets event**
5. Callback extracts 1 line, returns
6. Event not signaled anymore → **no more callbacks, 1 line stuck in buffer**

### Proposed Fix:
```c
// Only reset event if BOTH network AND buffer are empty
if (!(buffer_condition & FD_READ))
    ResetEvent(...);
```

---

## Patch 4: Make FD_CLOSE Sticky (Issue #40, Patch 60053)

### Problem:
FD_CLOSE might not be level-triggered like FD_READ, so it could be lost while reading buffered data.

### Fix (from Kenneth Haley's patch 2):
Make `channel->has_been_closed` sticky once set, ensuring HUP is always reported.

This is the one thing Tor Lillqvist said he would merge:
> "I could add the stickyness of FD_CLOSE"

---

## Patch 5: Add Missing WSAEventSelect (Issue #214) - SOLVED DIFFERENTLY

### Location: `giowin32.c`, `g_io_channel_win32_make_pollfd()`

### Problem:
Creates event object but **never associates it with the socket**!

### Our Solution:
Rather than adding `WSAEventSelect` in `make_pollfd`, we:
1. Reset `event_mask = 0` in `create_watch()` to force `prepare()` to always call `WSAEventSelect`
2. Remove the `ever_writable` guard on `WSASetEvent` in `prepare()` so manually-set events work for new watches
3. Handle manually-set events in `check()` to prevent busy-looping

This is a more targeted fix that works within the existing architecture rather than restructuring the event creation flow.

---

## Implementation Status

### What Was Applied
Our fix combines ideas from Patches 1 and 5 with a new insight:

1. **Patch 1 (WSAEventSelect failure handling)** - Applied
2. **Patch 2 (prepare return value)** - Not needed for the re-registration bug
3. **Patch 3 (event reset with buffered data)** - Not needed for the re-registration bug
4. **Patch 4 (FD_CLOSE sticky)** - Not yet applied, consider for completeness
5. **Patch 5 (missing WSAEventSelect)** - Solved differently (see above)

### Additional changes not in original patches:
- `event_mask = 0` reset in `create_watch()` and `finalize()`
- Removed `ever_writable` guard on `WSASetEvent` in `prepare()`
- Manual event detection + `ResetEvent` in `check()` to prevent busy-looping

### Busy-Wait Issue: SOLVED

Tor Lillqvist's original concern about busy-waiting was valid - we hit it too when we first removed the `ever_writable` guard. The fix is the manual event detection in `check()`: when `revents != 0` but `WSAEnumNetworkEvents` returns 0 events and `ever_writable` is false, we know the event was manually set. We set `ever_writable = TRUE` and call `ResetEvent` to stop the loop.

---

## Patch Files References

From Issue #40:
- **Patch 60050** - "proposed patch" (Kenneth Haley) - Core fixes
- **Patch 60053** - "possible loss of FD_CLOSE" (Kenneth Haley) - Sticky FD_CLOSE
- **Patch 62490** - "diff to giowin32.c" (Tor Lillqvist) - His version of Kenneth's patches

From Issue #214:
- Original submission mentioned a patch but it's not in the markdown export

---

## Next Steps

1. Remove debug `g_print` statements from `shared/glib-source/giowin32.c`
2. Test with Deluge/Twisted to verify end-to-end
3. Prepare clean patch for upstream GLib submission
4. Consider also applying Patch 4 (FD_CLOSE sticky) for robustness
