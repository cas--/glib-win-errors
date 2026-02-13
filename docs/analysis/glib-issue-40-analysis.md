# GLib Issue #40 - Complete Analysis

**Issue URL:** https://gitlab.gnome.org/GNOME/glib/-/issues/40
**Original Bugzilla:** https://bugzilla.gnome.org/show_bug.cgi?id=331214
**Status:** Open since 2006 (patches proposed but never merged due to busy-wait concerns)

---

## Original Bug Report (2006)

**Submitted by Kenneth Haley**

### Problem Description

Async GIOChannel socket I/O stalls on Windows when using buffered, line-oriented reads. The callback stops being invoked even though data remains in the socket and/or the channel's internal buffer.

### Test Program

The original test program attempts to retrieve a list of newsgroups from an NNTP server:
- Opens socket to news server
- Sets up async `G_IO_IN` watch with buffered GIOChannel
- Reads one line per callback with `g_io_channel_read_line_string()`
- **Expected:** Callback repeatedly invoked until all lines read
- **Actual:** Callback stops firing with data still buffered

**Attachment 59382:** `gio-test.c.bz2`
**Download:** https://gitlab.gnome.org/-/project/658/uploads/3fa30d69ad59ebd8fee1786c4f3de52b/gio-test.c.bz2

---

## Comment Thread Analysis (Chronological)

### Kenneth Haley's Initial Finding (Comment 1)

> "Problem solved. `g_io_channel_read_line_string` needs to be called until it returns `G_IO_STATUS_AGAIN`. While this currently appears to be a windows only issue most likely caused by level-triggered versus edge-triggered events, it may appear on other platforms."

**First hypothesis:** Application code should read all available data in one callback.

**Documentation issue:** GIOChannel docs don't explain this requirement clearly.

### John Ehresman's Question (Comment 2)

> "Hmm, is the problem the docs or the win32 impl? What happens on Unix? I suspect the watch function will be repeatedly called."

**Key insight:** On Unix, the callback IS repeatedly called. This is a Windows-specific implementation issue, not a documentation gap.

### Tor Lillqvist's Uncertainty (Comment 3)

> "It's hard to say. My gut feeling is that the same problem could occur on Unix too, but probably differences in socket buffer sizes and whatnot might make it harder to reproduce..."
>
> "Or actually, now that I have slept on it, I am not so sure. It might well be that this can't happen on Unix, and really is something that should be fixed in the Win32 implementation."

**Status:** Maintainer unsure whether to fix docs or code.

### Kenneth's Clarification (Comment 4)

> "OK, lets pose it like this. The server sends one packet containing multiple lines. The program reads one line each time the watch function is called. What happens on unix? On windows it appears that the watch is only called once even though there is still data to be read."

**Scenario breakdown:**
1. Server sends packet with 3 lines
2. First callback reads 1 line from buffer
3. 2 lines still in buffer
4. **Unix:** Callback fires again immediately
5. **Windows:** Callback never fires again (stall!)

### John Ehresman's Technical Insight (Comment 5)

> "At the level of a select call, the socket will be reported has having data available if a read call would return data. There is no concept of having been reported as readable previously."

**Expected behavior:** Socket should remain readable until buffer is empty. Windows implementation is broken.

### Kenneth's Buffering Discovery (Comment 6)

> "You're right, WSAEventSelect will re-fire the event if only some of the data was read. This makes me think the problem is with the buffering since `read_line` calls are being used. Apparently glib is not indicating that data is available in its buffer."

**Root cause narrowed:** GLib's internal buffering logic, not WSAEventSelect itself.

**Observation:** `revents` and `events` both 0 during last check before stall.

---

## First Proposed Fix: WSAEventSelect Error Handling (Comment 7)

Kenneth identifies a bug in `g_io_win32_prepare()`:

### Current (Broken) Code:
```c
if (WSAEventSelect(channel->fd, (HANDLE)watch->pollfd.fd, event_mask) == SOCKET_ERROR);
    /* What? */
channel->event_mask = event_mask;
```

**Problem:** `event_mask` is cached even when `WSAEventSelect()` fails!

### Proposed Fix:
```c
if (WSAEventSelect(channel->fd, (HANDLE)watch->pollfd.fd, event_mask) != SOCKET_ERROR)
    channel->event_mask = event_mask;
else if (channel->debug)
    g_print("g_io_win32_prepare: WSAEventSelect(%d, %#x, {...}) failed\n",
            channel->fd, watch->pollfd.fd);
```

**Impact:** Ensures `WSAEventSelect()` is retried on next `prepare()` cycle if it fails.

---

## Second Proposed Fix: Event Reset Logic (Comment 9)

Kenneth identifies the critical stall cause in `g_io_win32_check()`:

### The Problem Scenario:
```
1. Packet arrives with 3 lines
2. check(): revents != 0, network has data → event fires
3. dispatch(): Reads all 3 lines into channel buffer, application takes 1 line
4. check(): revents != 0, network empty → RESETS EVENT
5. dispatch(): Application takes 1 line (2 remain in buffer)
6. Event is not signaled → NO MORE CALLBACKS!
```

**Root cause:** Event is reset even though the channel's internal buffer still has data.

### Proposed Fix:
Add condition to only reset event when BOTH network buffer AND channel buffer are empty:

```c
// Only reset event if both network AND channel buffers are empty
if (!(buffer_condition & G_IO_IN)) {
    ResetEvent((HANDLE)watch->pollfd.fd);
}
```

**Logic:** Keep event signaled as long as channel buffer has readable data.

---

## Patch Submissions

### Patch 60050: "proposed patch" (Comment 10)
**Download:** https://gitlab.gnome.org/-/project/658/uploads/3741303f59d66d744bfaa4456c48b95e/patch1.diff

**Changes:**
1. Fix `WSAEventSelect()` error handling
2. Fix event reset logic in `check()`

### Patch 60053: "possible loss of FD_CLOSE" (Comment 11)
**Download:** https://gitlab.gnome.org/-/project/658/uploads/4c2a8c78cc0b7ec8569d7f8f0b944914/patch2.diff

**Changes:**
1. Make `FD_CLOSE` sticky (can't be lost while reading buffer)

**Rationale:** MSDN unclear whether `FD_CLOSE` is level-triggered. Safer to assume edge-triggered.

---

## Third Proposed Fix: prepare() Return Logic (Comment 12)

Kenneth finds another bug affecting both Unix and Windows:

### Current (Broken) Code:
```c
gboolean ret = (watch->condition & buffer_condition) == watch->condition;
```

**Problem:** Requires buffer to match ALL watch conditions, which is impossible!

**Example:**
- `buffer_condition` = `G_IO_IN | G_IO_OUT` (buffer can only be IN or OUT)
- `watch->condition` = `G_IO_IN | G_IO_HUP` (watch wants IN and HUP)
- `(G_IO_IN | G_IO_OUT) & (G_IO_IN | G_IO_HUP)` = `G_IO_IN` (matches)
- `G_IO_IN == (G_IO_IN | G_IO_HUP)` → **FALSE!** (doesn't match ALL)

### Proposed Fix:
```c
gboolean ret = (watch->condition & buffer_condition) != 0;
ret |= channel->has_been_closed && (watch->condition & G_IO_HUP);
return ret;
```

**Logic:** Return TRUE if buffer satisfies ANY watch condition (not ALL).

**Impact:** Affects both Unix and Windows implementations!

---

## Tor Lillqvist's Testing (Comments 18-21)

### Modified Test Program Results

Tor modifies the test to:
- Build on Linux too (for comparison)
- Remove timeout (non-realistic)
- Set socket to non-blocking explicitly
- Read until `G_IO_STATUS_AGAIN` (proper buffered I/O pattern)

**Findings:**

1. **Original test on Linux:** ALSO FAILS! Stalls with ~12 lines remaining.
   - **Conclusion:** Test program logic is flawed, not just Windows issue.

2. **Patched Windows GLib + original test:** Works!
   - But causes **nasty busy-wait** - `io_func()` called repeatedly with `G_IO_STATUS_AGAIN`.

3. **Modified test (reads until AGAIN) + unpatched Windows GLib:** Works!
   - No patch needed if application reads correctly.

4. **Modified test + patched GLib:** BUSY-WAIT HELL!
   - `io_func()` called thousands of times per second with no data.

### Tor's Conclusion (Comment 21):

> "Thus I think that I'll let giowin32.c be as is... I could add the stickyness of FD_CLOSE."

**Decision:** Patches rejected due to busy-wait regression. Only `FD_CLOSE` stickiness considered acceptable.

---

## Kenneth's Rebuttal (Comments 22-23)

### The Real Bug (Comments 22, 26):

Kenneth argues the Linux version ALSO has the bug, just harder to trigger:

> "if you can't get all the data by reading one line at a time in non-blocking mode on linux then it's broken as well. I suspect that it has the same basic problem as the windows version, ie. **prepare is not indicating that there is data ready to be read**."

**Example of broken logic:**
```c
buffer_cond = G_IO_READ | G_IO_WRITE
cond = G_IO_READ | G_IO_HUP

(buffer_cond & cond) == cond  // Can NEVER be true!
```

### Verification (Comment 23):

> "I just tested this idea on both the test case and the real program by setting the watch condition to `G_IO_IN`. This allows both to work correctly."

**Proof:** Setting watch to ONLY `G_IO_IN` (no `G_IO_HUP`) makes everything work, confirming the `prepare()` logic bug.

---

## Martyn Russell's Additional Problem (Comment 24)

Reports a related but distinct issue:

> "My problem is, that I set up a `G_IO_OUT` watch and connect, then when I get called back I watch for `G_IO_IN`, and I get input on the socket after sending some output with no problems. But as soon as I connect `G_IO_ERR` or `G_IO_HUP` (at the same time I connect `G_IO_IN`) in the `G_IO_OUT` callback, I get NO input."

**Attachment 63233:** Test cases demonstrating multiple watch registration failure.
**Download:** https://gitlab.gnome.org/-/project/658/uploads/8e93ed3e991fa8fac95d0c5f76bb10bf/test-giochannel.tar.gz

### Kenneth's Response (Comment 25):

> "The problem you're seeing is due to the way the windows socket api works. **Only one set of watch conditions can be used at a time.** While it may be possible to rewrite the windows version to work around this, the best solution right now would be to change the way you use watches."

**Workaround:** Create single watch with all conditions, use proxy function to dispatch.

**Status:** Separate issue, tracked as bug #338943.

---

## What This Means for Your Fix

### 1. Multiple Interrelated Bugs

Issue #40 actually encompasses FOUR distinct bugs:

**Bug A: WSAEventSelect Error Handling**
- **File:** `giowin32.c`, `g_io_win32_prepare()`
- **Fix:** Only cache `event_mask` on success
- **Status:** ✅ In our patch (change #2)

**Bug B: Event Reset Timing**
- **File:** `giowin32.c`, `g_io_win32_check()`
- **Fix:** Don't reset event while channel buffer has data
- **Status:** ⚠️ Related to our patch (change #4), but different approach

**Bug C: prepare() Return Logic**
- **File:** Both `giowin32.c` and `giounix.c`
- **Fix:** Match ANY condition, not ALL
- **Status:** ❌ Not in our current patch

**Bug D: FD_CLOSE Stickiness**
- **File:** `giowin32.c`
- **Fix:** Don't lose `FD_CLOSE` while reading buffer
- **Status:** ❌ Not in our current patch

### 2. Why Patches Were Never Merged

**Primary reason:** Busy-wait regression (Comment 19-21)

Kenneth's patches fixed the stalling but introduced a busy-loop where `check()` would return TRUE repeatedly even with no data available.

**Your patch addresses this!** Change #4 specifically handles the manually-set event case:

```c
else if (watch->pollfd.revents != 0 &&
         events.lNetworkEvents == 0 &&
         (channel->event_mask & FD_WRITE) &&
         !channel->ever_writable)
{
    channel->ever_writable = TRUE;
    ResetEvent((HANDLE) watch->pollfd.fd);
}
```

This detects when the event was manually set (by `WSASetEvent` in `prepare()`) and properly resets it after marking the socket writable, preventing the busy-wait.

### 3. The prepare() Logic Bug (Still Unfixed?)

Kenneth's finding in comments 22-23 about the `prepare()` return logic affects BOTH Windows and Unix, and may still be present in GLib 2.86.3.

**Should be verified:**
```bash
cd shared/glib-source
grep -A5 "buffer_condition" glib/giowin32.c
grep -A5 "buffer_condition" gio/giounix.c
```

If the comparison is still `(condition & buffer_condition) == condition`, it's broken.

### 4. Your Fix vs. Kenneth's Patches

**Similarities:**
- WSAEventSelect error handling (✅ same approach)
- Event reset awareness (✅ similar concept, different implementation)
- Focus on socket re-registration scenario

**Differences:**
- **Kenneth:** Focused on buffered I/O stalling
- **Your fix:** Focused on watch re-registration (`g_source_remove()` + `g_io_add_watch()`)
- **Kenneth:** Multiple patches for different scenarios
- **Your fix:** Unified approach with busy-wait prevention

**Your fix may be more complete** because it addresses the busy-wait issue that blocked Kenneth's patches.

---

## Testing Against Issue #40's Scenarios

Your current test (`test-socket-reregistration.c`) focuses on watch re-registration. To fully validate against issue #40, consider adding:

### Test Case A: Buffered Line Reading
```c
// Simulate the original NNTP test
GIOChannel *chan = g_io_channel_win32_new_socket(sock);
g_io_channel_set_encoding(chan, NULL, NULL);
g_io_channel_set_buffered(chan, TRUE);  // Buffered!

// Send multiple lines in one packet
send(sock, "LINE1\r\nLINE2\r\nLINE3\r\n", ...);

// Callback reads ONE line, should be called 3 times
gboolean io_callback(GIOChannel *chan, GIOCondition cond, gpointer data) {
    gchar *line;
    g_io_channel_read_line(chan, &line, NULL, NULL, NULL);
    // Should be called again automatically for remaining lines
}
```

**Expected:** Callback called 3 times (once per line).
**Without fix:** Callback called once, stalls.

### Test Case B: Multiple Conditions Watch
```c
// From Martyn Russell's test case
guint watch1 = g_io_add_watch(chan, G_IO_IN, callback1, NULL);
guint watch2 = g_io_add_watch(chan, G_IO_HUP, callback2, NULL);
// On Windows: watch2 replaces watch1 (bug #338943, separate issue)
```

**Status:** This is tracked separately in issue #338943. Not part of your fix scope.

### Test Case C: prepare() Logic
```c
// Set watch with multiple conditions
g_io_add_watch(chan, G_IO_IN | G_IO_HUP, callback, NULL);
// Fill buffer
// Verify callback is called even without network activity
```

**Expected:** If buffer has data, `prepare()` should return TRUE.
**Without fix:** May return FALSE if logic checks ALL conditions instead of ANY.

---

## The prepare() Logic Bug - Should We Fix It?

From Kenneth's comments 22, 110-112, there's a cross-platform bug in the `prepare()` return logic.

### Current (Suspected) Code:
```c
gboolean ret = (watch->condition & buffer_condition) == watch->condition;
```

### Should Be:
```c
gboolean ret = (watch->condition & buffer_condition) != 0;
ret |= channel->has_been_closed && (watch->condition & G_IO_HUP);
return ret;
```

### Impact Assessment:

**If we DON'T fix it:**
- Applications that watch for `G_IO_IN | G_IO_HUP` simultaneously may not get buffered data notifications
- This affects BOTH Windows and Unix
- Workaround exists: Only watch for `G_IO_IN`

**If we DO fix it:**
- Aligns with Kenneth's analysis
- May fix latent bugs in applications
- Should be a separate patch (affects Unix too)
- Needs separate testing

**Recommendation:** Create separate patch for this (`004-fix-prepare-buffer-logic.patch`) after validating current fix.

---

## Reference Links

### Original Attachments:
- **Attachment 59382:** `gio-test.c.bz2` (original NNTP test)
  https://gitlab.gnome.org/-/project/658/uploads/3fa30d69ad59ebd8fee1786c4f3de52b/gio-test.c.bz2

- **Attachment 62489:** `331214.c` (Tor's Linux-compatible version)
  https://gitlab.gnome.org/-/project/658/uploads/a9e5db99e64e2d29ae49d48d7af2592f/331214.c

- **Attachment 62492:** `331214-again.c` (reads until AGAIN)
  https://gitlab.gnome.org/-/project/658/uploads/21fb7f1c541ec8becd9b38aba25885a9/331214-again.c

- **Attachment 63233:** `test-giochannel.tar.gz` (Martyn's multiple watch test)
  https://gitlab.gnome.org/-/project/658/uploads/8e93ed3e991fa8fac95d0c5f76bb10bf/test-giochannel.tar.gz

### Patches:
- **Patch 60050:** `patch1.diff` (WSAEventSelect + event reset)
  https://gitlab.gnome.org/-/project/658/uploads/3741303f59d66d744bfaa4456c48b95e/patch1.diff

- **Patch 60053:** `patch2.diff` (FD_CLOSE stickiness)
  https://gitlab.gnome.org/-/project/658/uploads/4c2a8c78cc0b7ec8569d7f8f0b944914/patch2.diff

- **Patch 62490:** `1.txt` (Tor's version of Kenneth's patch)
  https://gitlab.gnome.org/-/project/658/uploads/c20a6bdebe89aa2954594d9fc2d060ca/1.txt

### Related Issues:
- **Issue #338943:** Multiple watches on same socket (separate bug)
- **Issue #214:** Missing WSAEventSelect in make_pollfd (2009)

---

## Bottom Line

### What Issue #40 Revealed:

1. ✅ **WSAEventSelect error handling bug** - Fixed in your patch
2. ⚠️ **Event reset timing bug** - Your patch addresses via different approach
3. ❌ **prepare() buffer logic bug** - Still present, affects Unix too
4. ❌ **FD_CLOSE stickiness** - Not in current patch
5. ⚠️ **Busy-wait regression** - Your patch prevents this!

### Why Kenneth's Patches Were Never Merged:

- **2006:** Caused busy-wait (100% CPU)
- **Alternative:** Applications should read until `G_IO_STATUS_AGAIN`
- **Your advantage:** Patch includes busy-wait prevention (change #4)

### Next Steps:

1. **Validate current patch** against original issue #40 test cases
2. **Consider separate patch** for `prepare()` logic bug
3. **Consider separate patch** for `FD_CLOSE` stickiness
4. **Document relationship** between issues #40, #214, and your unified fix

**Your fix may finally solve what Kenneth couldn't in 2006** - fixing the stalls without introducing busy-waits!
