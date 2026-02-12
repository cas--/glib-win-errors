#!/usr/bin/env python3
"""
Minimal reproduction of GLib Windows socket event delivery bugs.

Reproduces the issues documented in:
- https://gitlab.gnome.org/GNOME/glib/-/issues/214 (missing WSAEventSelect)
- https://gitlab.gnome.org/GNOME/glib/-/issues/40 (async io stalls)
- https://bugzilla.gnome.org/show_bug.cgi?id=766396 (io_add_watch broken)

And the Twisted GI reactor workarounds described in:
- twisted/.local/PR_DESCRIPTION.md

Expected on Linux: All tests pass immediately
Expected on Windows: Tests 2+ fail/hang (GLib socket event delivery broken)
"""

import sys
import time
import socket
import threading

import gi
gi.require_version('GLib', '2.0')
from gi.repository import GLib

TIMEOUT_SECONDS = 10


def create_connected_pair():
    """Create a connected TCP socket pair using a loopback server."""
    server = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    server.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    server.bind(('127.0.0.1', 0))
    server.listen(1)
    port = server.getsockname()[1]

    client = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    client.connect(('127.0.0.1', port))

    peer, _ = server.accept()
    server.close()

    client.setblocking(False)
    peer.setblocking(False)

    return client, peer


def make_watch_target(fd):
    """Wrap fd in IOChannel on Windows (required by GLib)."""
    if sys.platform == 'win32':
        return GLib.IOChannel.win32_new_socket(fd)
    return fd


class TestResult:
    def __init__(self, name):
        self.name = name
        self.passed = None
        self.elapsed = 0.0
        self.detail = ""

    def __str__(self):
        icon = "PASS" if self.passed else "FAIL" if self.passed is False else "SKIP"
        return f"[{icon}] {self.name} ({self.elapsed:.2f}s) {self.detail}"


# ---------------------------------------------------------------------------
# Test 1: Basic OUT event delivery
# Verifies that GLib delivers an OUT event for a writable socket.
# This should work on all platforms.
# ---------------------------------------------------------------------------
def test_basic_out_event():
    result = TestResult("Basic OUT event delivery")
    client, peer = create_connected_pair()
    loop = GLib.MainLoop()
    start = time.time()

    def on_writable(fd, condition):
        result.elapsed = time.time() - start
        result.passed = True
        result.detail = "OUT event delivered"
        loop.quit()
        return False

    def on_timeout():
        result.elapsed = time.time() - start
        result.passed = False
        result.detail = "OUT event never arrived"
        loop.quit()
        return False

    target = make_watch_target(client.fileno())
    GLib.io_add_watch(target, GLib.IO_OUT, on_writable)
    GLib.timeout_add_seconds(TIMEOUT_SECONDS, on_timeout)

    loop.run()
    client.close()
    peer.close()
    return result


# ---------------------------------------------------------------------------
# Test 2: OUT event after source_remove / io_add_watch cycle
# This is THE bug. After removing and re-registering a watch,
# GLib on Windows fails to deliver the OUT event.
# Twisted workaround: callLater(0) flush after addWriter()
# ---------------------------------------------------------------------------
def test_reregistration_out_event():
    result = TestResult("OUT event after re-registration (THE BUG)")
    client, peer = create_connected_pair()
    loop = GLib.MainLoop()
    phase = {"value": 1}
    watch_id = {"value": None}
    start = time.time()

    def on_writable(fd, condition):
        if phase["value"] == 1:
            # Phase 1: Initial event received (should always work)
            print(f"  Phase 1: Initial OUT event received ({time.time() - start:.2f}s)")

            # Remove the watch
            if watch_id["value"]:
                GLib.source_remove(watch_id["value"])
                watch_id["value"] = None

            # Re-register - THIS IS WHERE IT BREAKS ON WINDOWS
            phase["value"] = 2
            target = make_watch_target(client.fileno())
            watch_id["value"] = GLib.io_add_watch(target, GLib.IO_OUT, on_writable)
            print(f"  Phase 2: Re-registered, waiting for OUT event...")
            return False

        elif phase["value"] == 2:
            # Phase 2: Event after re-registration
            result.elapsed = time.time() - start
            result.passed = True
            result.detail = "OUT event delivered after re-registration"
            loop.quit()
            return False

        return False

    def on_timeout():
        result.elapsed = time.time() - start
        result.passed = False
        result.detail = (
            f"OUT event NOT delivered after re-registration "
            f"(hung for {result.elapsed:.1f}s)"
        )
        loop.quit()
        return False

    target = make_watch_target(client.fileno())
    watch_id["value"] = GLib.io_add_watch(target, GLib.IO_OUT, on_writable)
    GLib.timeout_add_seconds(TIMEOUT_SECONDS, on_timeout)

    loop.run()
    client.close()
    peer.close()
    return result


# ---------------------------------------------------------------------------
# Test 3: Rapid re-registration cycles
# Simulates Twisted's pattern of frequently adding/removing writers.
# Each doWrite() call does: removeWriter() then addWriter()
# ---------------------------------------------------------------------------
def test_rapid_reregistration():
    result = TestResult("Rapid re-registration cycles (x10)")
    client, peer = create_connected_pair()
    loop = GLib.MainLoop()
    cycle = {"count": 0, "target_cycles": 10}
    watch_id = {"value": None}
    start = time.time()

    def on_writable(fd, condition):
        cycle["count"] += 1

        if cycle["count"] >= cycle["target_cycles"]:
            result.elapsed = time.time() - start
            result.passed = True
            result.detail = f"All {cycle['target_cycles']} cycles completed"
            loop.quit()
            return False

        # Remove and re-add (simulates Twisted writer pattern)
        if watch_id["value"]:
            GLib.source_remove(watch_id["value"])
            watch_id["value"] = None

        target = make_watch_target(client.fileno())
        watch_id["value"] = GLib.io_add_watch(target, GLib.IO_OUT, on_writable)
        return False

    def on_timeout():
        result.elapsed = time.time() - start
        result.passed = False
        result.detail = (
            f"Stalled after {cycle['count']}/{cycle['target_cycles']} cycles"
        )
        loop.quit()
        return False

    target = make_watch_target(client.fileno())
    watch_id["value"] = GLib.io_add_watch(target, GLib.IO_OUT, on_writable)
    GLib.timeout_add_seconds(TIMEOUT_SECONDS, on_timeout)

    loop.run()
    client.close()
    peer.close()
    return result


# ---------------------------------------------------------------------------
# Test 4: IN event delivery (read notification)
# Verifies that GLib delivers IN events when data is available.
# ---------------------------------------------------------------------------
def test_in_event():
    result = TestResult("IN event delivery (read notification)")
    client, peer = create_connected_pair()
    loop = GLib.MainLoop()
    start = time.time()

    def on_readable(fd, condition):
        result.elapsed = time.time() - start
        result.passed = True
        result.detail = "IN event delivered"
        loop.quit()
        return False

    def send_data():
        time.sleep(0.1)
        peer.sendall(b"hello")

    def on_timeout():
        result.elapsed = time.time() - start
        result.passed = False
        result.detail = "IN event never arrived"
        loop.quit()
        return False

    # Send data from peer after short delay
    t = threading.Thread(target=send_data, daemon=True)
    t.start()

    target = make_watch_target(client.fileno())
    GLib.io_add_watch(target, GLib.IO_IN, on_readable)
    GLib.timeout_add_seconds(TIMEOUT_SECONDS, on_timeout)

    loop.run()
    client.close()
    peer.close()
    return result


# ---------------------------------------------------------------------------
# Test 5: IN event after re-registration
# Same re-registration bug but for read events.
# ---------------------------------------------------------------------------
def test_reregistration_in_event():
    result = TestResult("IN event after re-registration")
    client, peer = create_connected_pair()
    loop = GLib.MainLoop()
    phase = {"value": 1}
    watch_id = {"value": None}
    start = time.time()
    data_sent = {"value": False}

    def send_more_data():
        time.sleep(0.2)
        peer.sendall(b"world")

    def on_readable(fd, condition):
        if phase["value"] == 1:
            # Read the data
            if isinstance(fd, int):
                client.recv(1024)
            else:
                fd.read_chars(1024)
            print(f"  Phase 1: Initial IN event received ({time.time() - start:.2f}s)")

            # Remove and re-register
            if watch_id["value"]:
                GLib.source_remove(watch_id["value"])
                watch_id["value"] = None

            phase["value"] = 2
            target = make_watch_target(client.fileno())
            watch_id["value"] = GLib.io_add_watch(target, GLib.IO_IN, on_readable)
            print(f"  Phase 2: Re-registered, sending more data...")

            # Send more data after re-registration
            t = threading.Thread(target=send_more_data, daemon=True)
            t.start()
            return False

        elif phase["value"] == 2:
            result.elapsed = time.time() - start
            result.passed = True
            result.detail = "IN event delivered after re-registration"
            loop.quit()
            return False

        return False

    def on_timeout():
        result.elapsed = time.time() - start
        result.passed = False
        result.detail = "IN event NOT delivered after re-registration"
        loop.quit()
        return False

    # Send initial data
    peer.sendall(b"hello")

    target = make_watch_target(client.fileno())
    watch_id["value"] = GLib.io_add_watch(target, GLib.IO_IN, on_readable)
    GLib.timeout_add_seconds(TIMEOUT_SECONDS, on_timeout)

    loop.run()
    client.close()
    peer.close()
    return result


# ---------------------------------------------------------------------------
# Test 6: Raw fd without IOChannel (Windows-specific)
# On Windows, GLib requires IOChannel wrapping for sockets.
# This test uses raw fd to confirm that's the case.
# ---------------------------------------------------------------------------
def test_raw_fd_no_iochannel():
    if sys.platform != 'win32':
        result = TestResult("Raw fd without IOChannel (Windows-only)")
        result.passed = True
        result.detail = "Skipped on non-Windows"
        return result

    result = TestResult("Raw fd without IOChannel (should fail on Windows)")
    client, peer = create_connected_pair()
    loop = GLib.MainLoop()
    start = time.time()

    def on_writable(fd, condition):
        result.elapsed = time.time() - start
        result.passed = True
        result.detail = "Surprisingly worked with raw fd!"
        loop.quit()
        return False

    def on_timeout():
        result.elapsed = time.time() - start
        result.passed = False
        result.detail = "Raw fd failed (expected - IOChannel required)"
        loop.quit()
        return False

    try:
        # Use raw fd WITHOUT IOChannel wrapping
        GLib.io_add_watch(client.fileno(), GLib.IO_OUT, on_writable)
        GLib.timeout_add_seconds(TIMEOUT_SECONDS, on_timeout)
        loop.run()
    except Exception as e:
        result.elapsed = time.time() - start
        result.passed = False
        result.detail = f"Exception: {e}"

    client.close()
    peer.close()
    return result


def main():
    print("=" * 70)
    print("GLib Windows Socket Event Delivery Bug Reproduction")
    print("=" * 70)
    print(f"Platform:     {sys.platform}")
    print(f"Python:       {sys.version}")
    print(f"GLib version: {GLib.MAJOR_VERSION}.{GLib.MINOR_VERSION}.{GLib.MICRO_VERSION}")
    print(f"Timeout:      {TIMEOUT_SECONDS}s per test")
    print()

    tests = [
        test_basic_out_event,
        test_reregistration_out_event,
        test_rapid_reregistration,
        test_in_event,
        test_reregistration_in_event,
        test_raw_fd_no_iochannel,
    ]

    results = []
    for i, test_fn in enumerate(tests, 1):
        test_name = test_fn.__name__.replace('_', ' ').title()
        print(f"--- Test {i}/{len(tests)}: {test_name} ---")
        try:
            result = test_fn()
        except Exception as e:
            result = TestResult(test_fn.__name__)
            result.passed = False
            result.detail = f"Exception: {e}"
        results.append(result)
        print(f"  {result}")
        print()

    # Summary
    print("=" * 70)
    print("SUMMARY")
    print("=" * 70)
    passed = sum(1 for r in results if r.passed)
    failed = sum(1 for r in results if r.passed is False)
    for r in results:
        print(f"  {r}")
    print()
    print(f"Passed: {passed}/{len(results)}  Failed: {failed}/{len(results)}")

    if failed > 0 and sys.platform == 'win32':
        print()
        print("CONFIRMED: GLib Windows socket event delivery bugs present.")
        print("See glib/giowin32.c for the root cause.")
    elif failed == 0:
        print()
        print("All tests passed - GLib socket events working correctly.")


if __name__ == '__main__':
    main()
