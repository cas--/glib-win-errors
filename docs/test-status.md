# GLib Windows Socket Test Status

## Test Suite: `shared/tests/test_glib_with_pytest.py`

Comprehensive test suite covering all known GLib Windows socket event delivery issues.

### Test Results (Current State)

| Test | Status | Issue | Description |
|------|--------|-------|-------------|
| test_01_basic_out_event | ✅ PASS | - | Basic write event delivery |
| test_02_reregistration_out_event | ❌ FAIL | #40-A | OUT event after watch re-registration |
| test_03_rapid_reregistration | ❌ FAIL | #40-A | Rapid re-registration cycles (x10) |
| test_04_hup_with_pending_data | ✅ PASS | #40-B | G_IO_HUP when FD_CLOSE + FD_READ arrive together |
| test_05_hup_sticky_after_drain | ✅ PASS | #40-D | G_IO_HUP delivered on multiple polls (FD_CLOSE stickiness) |
| test_06_hup_after_watch_gap | ✅ PASS | #40-E | G_IO_HUP when peer closes during watch gap |
| test_07_reconnect_to_closed_port | ⚠️ XFAIL | New | Reconnect to closed port gets OUT instead of ERR |

**Overall: 4/7 passing, 2 failing, 1 expected failure**

---

## Issue Breakdown

### ✅ Fixed Issues

#### Issue #40-B: FD_CLOSE Suppression (Commit `5216bde`)
- **Problem:** When FD_READ and FD_CLOSE arrive together, G_IO_HUP was suppressed
- **Root Cause:** FD_CLOSE → G_IO_HUP mapping was gated on `revents == 0`
- **Fix:** Moved mapping outside else-block, removed gate
- **Test:** `test_04_hup_with_pending_data` ✅

#### Issue #40-D: FD_CLOSE Stickiness (Commit `7ff0de0`)
- **Problem:** FD_CLOSE is edge-triggered, lost on subsequent polls
- **Root Cause:** `last_events` overwritten each cycle
- **Fix:** Preserve FD_CLOSE in `last_events` across polls
- **Test:** `test_05_hup_sticky_after_drain` ✅

#### Issue #40-E: FD_CLOSE Lost During Watch Gap (Uncommitted)
- **Problem:** Peer closes while no watch active, FD_CLOSE lost
- **Root Cause:** FD_CLOSE is edge-triggered, fires only once
- **Fix:** Probe with `recv(MSG_PEEK)` in `prepare()` to detect EOF
- **Test:** `test_06_hup_after_watch_gap` ✅

---

### ❌ Broken Issues

#### Issue #40-A: Watch Re-registration (REGRESSED)
- **Problem:** After removing and re-adding a write watch, G_IO_OUT is not delivered
- **Root Cause:** FD_WRITE is edge-triggered, won't fire again
- **Original Fix:** `WSASetEvent()` in `prepare()` + synthesis block in `check()`
- **Current State:** **BROKEN** by reconnect fix attempts
- **Tests:** `test_02_reregistration_out_event` ❌, `test_03_rapid_reregistration` ❌

**Why It Broke:**
The fix for watch re-registration requires calling `WSASetEvent()` in `prepare()` for sockets with FD_WRITE in their event mask. This triggers a synthesis block in `check()` that sets `ever_writable = TRUE`. However, this breaks connecting sockets (test_07) because:

1. Connecting socket created with `ever_writable = FALSE`
2. `prepare()` calls `WSASetEvent()` (optimization for re-registration)
3. Synthesis block sees manual event, sets `ever_writable = TRUE`
4. "Regardless" block synthesizes G_IO_OUT forever (busy-loop)
5. FD_CONNECT error never delivered

Guards attempted:
- `channel->ever_writable` in `prepare()` — breaks re-registration (new channel has `ever_writable = FALSE`)
- `!(channel->last_events & FD_CLOSE)` — breaks test_04 (FD_CLOSE delivered on first poll)
- Clearing `ever_writable` in `finalize()` — breaks re-registration (same channel reused)

**Root Architectural Issue:**
`ever_writable` is **channel-scoped** but needs to be **fd-scoped** for correct behavior:
- Re-registration creates a new channel for the same fd → needs to inherit `ever_writable = TRUE`
- Reconnect creates a new channel for a reused fd → needs `ever_writable = FALSE`

Without a global fd→state registry, we can't distinguish these cases.

---

### ⚠️ New Issue: Reconnect to Closed Port

#### Test 07: Reconnect Gets OUT Instead of ERR
- **Problem:** After first connection closes, reconnecting to the closed port gets G_IO_OUT with error 0 instead of connection refused
- **Expected:** G_IO_ERR or G_IO_HUP with `WSAECONNREFUSED`
- **Actual:** G_IO_OUT with error code 0 ("Connected")
- **Test:** `test_07_reconnect_to_closed_port` ⚠️ (marked XFAIL)

**Sequence:**
1. Connect to server → FD_WRITE fires → `ever_writable = TRUE`
2. Server closes gracefully → FD_CLOSE → G_IO_HUP ✅
3. Client reconnects to closed port
4. New channel created, but old channel's state might leak
5. Gets G_IO_OUT instead of connection error

**Related to:** Twisted `test_reconnect` failure (gets `ConnectionDone` instead of `ConnectionRefusedError`)

---

## Current Code State

### Uncommitted Changes
- `recv(MSG_PEEK)` probe in `prepare()` (for test_06)
- Various failed attempts to fix test_02/03 vs test_07 conflict
- FD_CLOSE guards in synthesis block

### Last Known Working State
- **Commit `5216bde`**: FD_CLOSE suppression fix
  - Tests 01, 04 passing
  - Tests 02, 03 passing
  - Tests 05, 06, 07 not yet implemented

- **Commit `7ff0de0`**: FD_CLOSE stickiness fix
  - Tests 01, 04, 05 passing
  - Tests 02, 03 passing
  - Test 06 not yet implemented
  - Test 07 (Twisted `test_reconnect`) **REGRESSED**

---

## Recommended Path Forward

### Option A: Accept Re-registration Limitation
- Commit FD_CLOSE fixes (tests 04, 05, 06)
- Document test_02/03 as known limitation
- Note: Applications must write data after re-registration to trigger FD_WRITE

**Pros:** Clean solution, no hacks
**Cons:** Breaks Twisted writer pattern

### Option B: Implement FD Registry
- Create global `fd → ever_writable` mapping
- Persist across channel creation/destruction
- Clear on actual socket close (detect via `WSAEventSelect` failure)

**Pros:** Correct solution
**Cons:** Significant refactor, needs careful lifecycle management

### Option C: Heuristic Detection
- In `prepare()`, check if socket is ESTABLISHED via `getsockopt(TCP_INFO)` or similar
- Only call `WSASetEvent()` if socket is confirmed connected

**Pros:** No global state
**Cons:** Platform-specific, might not be reliable on Windows

---

## Test Documentation

Each test includes detailed comments explaining:
- What it tests
- Why the bug happens
- How the fix works
- What behavior is expected

Run with:
```bash
./glib-build-test.sh  # Builds GLib and runs all tests
```

Or on Windows:
```powershell
cd C:\Users\Docker\Desktop\Shared\tests
python test_glib_with_pytest.py
```

---

## Next Steps

1. **Decide on path forward** (Option A, B, or C above)
2. **Commit working fixes** (tests 04, 05, 06)
3. **Document limitations** (tests 02, 03, 07)
4. **Update Twisted tests** to work around limitations if needed
5. **Consider upstreaming** to GLib with full test suite
