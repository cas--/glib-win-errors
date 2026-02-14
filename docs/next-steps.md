# Next Steps & Open Investigations

## Current Status (2026-02-14)

### ✅ Completed Fixes

1. **FD_CLOSE/G_IO_HUP suppression** (commit `5216bde`) - When FD_READ and FD_CLOSE arrive together, G_IO_HUP was suppressed. Fixed by moving G_IO_HUP mapping outside else-block.

2. **FD_CLOSE stickiness** (commit `7ff0de0`) - FD_CLOSE is edge-triggered and was lost on subsequent polls. Fixed by preserving FD_CLOSE in `last_events` across poll cycles.

3. **FD_CLOSE lost during watch gap** (uncommitted) - When peer closes while no watch is active (Twisted pause/resume pattern), FD_CLOSE is lost. Fixed by probing with `recv(MSG_PEEK)` in `prepare()` to detect EOF and synthesize FD_CLOSE.

### ⚠️ Active Regression

**Problem:** `test_reconnect` regression introduced by FD_CLOSE stickiness fix (commit `7ff0de0`)

**Symptom:** Test expects `ConnectionRefusedError` but gets `ConnectionDone`. Takes 2s instead of hanging (progress!), but wrong exception type.

**Root Cause (Current Hypothesis):**

When a socket fd is closed and reused for a new connection:

1. First connection gets FD_CLOSE, which becomes sticky
2. First connection finalized → `last_events` cleared (fixed)
3. New channel created on same fd → `last_events = 0` (correct)
4. But `prepare()` calls `WSASetEvent()` for FD_WRITE writability optimization
5. This triggers `ever_writable` synthesis in `check()` even though socket is mid-connect
6. Once `ever_writable = TRUE`, the "Regardless" block keeps synthesizing G_IO_OUT forever
7. FD_CONNECT error never gets through

**The Real Problem:**

The FD_WRITE writability optimization in `prepare()` (lines 815-836) signals the event for **all** sockets with FD_WRITE in event_mask, including:
- Sockets mid-`connect()` (waiting for FD_CONNECT)
- Sockets that were reused after close

This causes the `ever_writable` synthesis block to fire prematurely, setting `ever_writable = TRUE` before the connection completes. Then the "Regardless" block synthesizes G_IO_OUT on every poll.

**Why getpeername() Doesn't Work:**

Debug output shows `getpeername(868)=0` succeeds even when `recv()` returns `WSAENOTCONN`. On Windows, `getpeername()` apparently returns the **old** peer address from the previous connection on this fd, even after the socket is closed and reconnecting.

**Current Approach:**

Guard `WSASetEvent()` in `prepare()` with `ever_writable` check — only signal for sockets that have already received FD_WRITE. But this breaks `test_02_reregistration_out_event` because re-registration on the same channel preserves `ever_writable = TRUE`.

**Next Steps:**

1. Understand the "Regardless" block semantics — should it synthesize G_IO_OUT for connecting sockets?
2. Consider making `ever_writable` watch-scoped instead of channel-scoped
3. Or find a reliable way to detect if socket is ESTABLISHED vs SYN_SENT

**Test Status:**
- GLib tests: 4/6 passing (test_02/03 fail with `ever_writable` guard)
- Twisted tests: 351/403 passing (test_reconnect regression, 2 platform difference failures)

---

## Deferred Investigations

### 1. Check prepare() Buffer Logic Bug (Issue #40, Bug C)

**What:** Kenneth Haley identified in 2006 that `prepare()` return logic is broken.

**The Bug:**
```c
// Current (suspected):
(watch->condition & buffer_condition) == watch->condition  // Requires ALL matches

// Should be:
(watch->condition & buffer_condition) != 0  // Requires ANY match
```

**Priority:** Medium - Separate from socket issues, affects buffered I/O

---

### 2. Validate Against Original Issue #40 Test Cases

**What:** Our tests focus on watch re-registration. Issue #40's original test was buffered line-oriented I/O.

**Action:** Download original test (gio-test.c.bz2) and verify our patch doesn't break buffered reads.

**Priority:** Medium

---

### 3. Test with Deluge

**What:** Once all tests pass, test with actual Deluge on Windows.

**Priority:** High - But only after regressions resolved

---

## Summary

**Current blocker:** test_reconnect regression needs resolution before we can commit the FD_CLOSE stickiness fix and paused transport fix.

**Core issue:** Need to prevent `ever_writable` synthesis for connecting sockets while still allowing FD_WRITE optimization for already-connected sockets.

**Options:**
- A) Fix "Regardless" block to not synthesize OUT for connecting sockets
- B) Make `ever_writable` watch-scoped (major refactor)
- C) Find better heuristic than `getpeername()` to detect ESTABLISHED state
- D) Revert stickiness fix and find alternative approach

**Recommendation:** Option A - Add guard to "Regardless" block checking if FD_CONNECT has been delivered (track in channel state).
