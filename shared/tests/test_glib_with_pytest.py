#!/usr/bin/env python3
"""
Pytest wrapper for GLib socket bug tests.
Generates a report that can be read remotely.
"""

import sys
import time
import socket
import pytest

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


class TestGLibSocketBugs:
    """Test suite for GLib Windows socket event delivery bugs."""

    def test_01_basic_out_event(self):
        """Test 1: Basic OUT event delivery (should always work)."""
        client, peer = create_connected_pair()
        loop = GLib.MainLoop()
        result = {"fired": False}
        start = time.time()

        def on_writable(fd, condition):
            result["fired"] = True
            result["elapsed"] = time.time() - start
            loop.quit()
            return False

        def on_timeout():
            result["elapsed"] = time.time() - start
            loop.quit()
            return False

        target = make_watch_target(client.fileno())
        GLib.io_add_watch(target, GLib.IO_OUT, on_writable)
        GLib.timeout_add_seconds(TIMEOUT_SECONDS, on_timeout)

        loop.run()
        client.close()
        peer.close()

        assert result["fired"], "OUT event never arrived"
        assert result["elapsed"] < 1.0, f"Took too long: {result['elapsed']:.2f}s"

    def test_02_reregistration_out_event(self):
        """Test 2: OUT event after re-registration (THE BUG)."""
        client, peer = create_connected_pair()
        loop = GLib.MainLoop()
        phase = {"value": 1}
        watch_id = {"value": None}
        result = {"phase2_fired": False}
        start = time.time()

        def on_writable(fd, condition):
            if phase["value"] == 1:
                # Phase 1: Initial event received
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
                result["phase2_fired"] = True
                result["elapsed"] = time.time() - start
                loop.quit()
                return False

            return False

        def on_timeout():
            result["elapsed"] = time.time() - start
            loop.quit()
            return False

        target = make_watch_target(client.fileno())
        watch_id["value"] = GLib.io_add_watch(target, GLib.IO_OUT, on_writable)
        GLib.timeout_add_seconds(TIMEOUT_SECONDS, on_timeout)

        loop.run()
        client.close()
        peer.close()

        assert result["phase2_fired"], f"OUT event NOT delivered after re-registration (hung for {result['elapsed']:.1f}s)"

    def test_03_rapid_reregistration(self):
        """Test 3: Rapid re-registration cycles (x10)."""
        client, peer = create_connected_pair()
        loop = GLib.MainLoop()
        cycle = {"count": 0, "target_cycles": 10}
        watch_id = {"value": None}
        start = time.time()

        def on_writable(fd, condition):
            cycle["count"] += 1

            if cycle["count"] >= cycle["target_cycles"]:
                cycle["elapsed"] = time.time() - start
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
            cycle["elapsed"] = time.time() - start
            loop.quit()
            return False

        target = make_watch_target(client.fileno())
        watch_id["value"] = GLib.io_add_watch(target, GLib.IO_OUT, on_writable)
        GLib.timeout_add_seconds(TIMEOUT_SECONDS, on_timeout)

        loop.run()
        client.close()
        peer.close()

        assert cycle["count"] >= cycle["target_cycles"], \
            f"Stalled after {cycle['count']}/{cycle['target_cycles']} cycles"

    def test_04_hup_with_pending_data(self):
        """Test 4: G_IO_HUP delivery when FD_CLOSE arrives with FD_READ.

        When the remote end sends data and then closes, WSAEnumNetworkEvents
        returns FD_READ|FD_CLOSE together. GLib must deliver G_IO_HUP even
        though FD_READ already set revents to G_IO_IN. Without the fix,
        G_IO_HUP is suppressed because the mapping is gated on revents == 0.
        """
        client, peer = create_connected_pair()
        loop = GLib.MainLoop()
        result = {"hup": False, "reads": 0}
        start = time.time()

        def on_event(fd, condition):
            if condition & GLib.IOCondition.HUP:
                result["hup"] = True
                result["elapsed"] = time.time() - start
                loop.quit()
                return False
            if condition & GLib.IOCondition.IN:
                result["reads"] += 1
                # Drain any data
                try:
                    client.recv(4096)
                except BlockingIOError:
                    pass
            return True

        def on_timeout():
            result["elapsed"] = time.time() - start
            loop.quit()
            return False

        target = make_watch_target(client.fileno())
        GLib.io_add_watch(target, GLib.IOCondition.IN | GLib.IOCondition.HUP, on_event)
        GLib.timeout_add_seconds(TIMEOUT_SECONDS, on_timeout)

        # Send data and close — triggers FD_READ + FD_CLOSE together
        peer.send(b"hello")
        time.sleep(0.01)
        peer.close()

        loop.run()
        client.close()

        assert result["hup"], \
            f"G_IO_HUP never delivered (got {result['reads']} reads, waited {result.get('elapsed', '?'):.1f}s)"

    def test_05_hup_sticky_after_drain(self):
        """Test 5: G_IO_HUP must persist across multiple poll cycles.

        FD_CLOSE is edge-triggered on Windows — WSAEnumNetworkEvents reports
        it only once. After the first delivery, subsequent polls return only
        FD_READ. If the application drains data on the first callback (getting
        IN|HUP) but keeps the watch alive, G_IO_HUP must continue to be
        delivered on subsequent polls. Without FD_CLOSE stickiness, the watch
        gets stuck delivering only G_IO_IN forever.
        """
        client, peer = create_connected_pair()
        loop = GLib.MainLoop()
        result = {"hup_count": 0, "in_count": 0, "target_hups": 3}
        start = time.time()

        def on_event(fd, condition):
            if condition & GLib.IOCondition.IN:
                result["in_count"] += 1
                # Drain any data
                try:
                    client.recv(4096)
                except BlockingIOError:
                    pass
            if condition & GLib.IOCondition.HUP:
                result["hup_count"] += 1
                if result["hup_count"] >= result["target_hups"]:
                    result["elapsed"] = time.time() - start
                    loop.quit()
                    return False
            return True

        def on_timeout():
            result["elapsed"] = time.time() - start
            loop.quit()
            return False

        target = make_watch_target(client.fileno())
        GLib.io_add_watch(target, GLib.IOCondition.IN | GLib.IOCondition.HUP, on_event)
        GLib.timeout_add_seconds(TIMEOUT_SECONDS, on_timeout)

        # Send data and close — first poll gets FD_READ|FD_CLOSE,
        # subsequent polls must still deliver G_IO_HUP
        peer.send(b"hello")
        time.sleep(0.01)
        peer.close()

        loop.run()
        client.close()

        assert result["hup_count"] >= result["target_hups"], \
            f"G_IO_HUP only delivered {result['hup_count']}/{result['target_hups']} times " \
            f"({result['in_count']} IN events, waited {result.get('elapsed', '?'):.1f}s)"


if __name__ == '__main__':
    print("=" * 70)
    print("GLib Windows Socket Event Delivery Bug Tests (pytest)")
    print("=" * 70)
    print(f"Platform:     {sys.platform}")
    print(f"Python:       {sys.version}")
    print(f"GLib version: {GLib.MAJOR_VERSION}.{GLib.MINOR_VERSION}.{GLib.MICRO_VERSION}")
    print(f"Timeout:      {TIMEOUT_SECONDS}s per test")
    print()

    # Run pytest with JSON report
    sys.exit(pytest.main([
        __file__,
        '-v',
        '--tb=short',
        '--json-report',
        '--json-report-file=test-report.json',
        '--json-report-indent=2'
    ]))
