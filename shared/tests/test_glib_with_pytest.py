#!/usr/bin/env python3
"""
Comprehensive test suite for GLib Windows socket event delivery issues.

Tests cover:
1. Basic write event delivery
2. Watch re-registration (same channel reuse)
3. Rapid re-registration cycles
4. FD_CLOSE suppression when FD_READ also present
5. FD_CLOSE stickiness across poll cycles
6. FD_CLOSE delivery when peer closes during watch gap
7. Socket close and reconnect to closed port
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


def create_listening_server():
    """Create a listening server socket."""
    server = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    server.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    server.bind(('127.0.0.1', 0))
    server.listen(1)
    port = server.getsockname()[1]
    return server, port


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
        """Test 2: OUT event after re-registration (issue #40 bug A)."""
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

    def test_06_hup_after_watch_gap(self):
        """Test 6: G_IO_HUP delivery when peer closes while no watch is active.

        Simulates Twisted's pauseProducing/resumeProducing pattern: the
        application removes the IO watch (pauses), the peer closes the
        connection, then a new watch is created (resumes). FD_CLOSE is
        edge-triggered and fires only once; if no watch was active when
        it fired, G_IO_HUP would never be delivered. The fix probes the
        socket state on watch creation to synthesise FD_CLOSE.
        """
        client, peer = create_connected_pair()
        loop = GLib.MainLoop()
        result = {"hup": False}
        watch_id = {"value": None}
        start = time.time()

        def on_initial(fd, condition):
            # Phase 1: got initial event, now remove watch (simulate pause)
            if watch_id["value"]:
                GLib.source_remove(watch_id["value"])
                watch_id["value"] = None

            # Close peer while no watch is active
            peer.close()
            time.sleep(0.05)  # Ensure FD_CLOSE fires during the gap

            # Phase 2: re-register watch (simulate resume)
            def on_resumed(fd2, condition2):
                if condition2 & GLib.IOCondition.HUP:
                    result["hup"] = True
                    result["elapsed"] = time.time() - start
                    loop.quit()
                    return False
                if condition2 & GLib.IOCondition.IN:
                    try:
                        client.recv(4096)
                    except BlockingIOError:
                        pass
                return True

            target = make_watch_target(client.fileno())
            watch_id["value"] = GLib.io_add_watch(
                target, GLib.IOCondition.IN | GLib.IOCondition.HUP, on_resumed)
            return False

        def on_timeout():
            result["elapsed"] = time.time() - start
            loop.quit()
            return False

        # Start with OUT watch to get an initial callback
        target = make_watch_target(client.fileno())
        watch_id["value"] = GLib.io_add_watch(target, GLib.IO_OUT, on_initial)
        GLib.timeout_add_seconds(TIMEOUT_SECONDS, on_timeout)

        loop.run()
        client.close()

        assert result["hup"], \
            f"G_IO_HUP never delivered after watch gap (waited {result.get('elapsed', '?'):.1f}s)"

    @pytest.mark.xfail(reason="Reconnect issue: gets ConnectionDone instead of ConnectionRefused")
    def test_07_reconnect_to_closed_port(self):
        """Test 7: Reconnect to closed port after first connection closes.

        This test replicates the Twisted test_reconnect scenario:
        1. Connect to server
        2. Server closes gracefully (FD_CLOSE with error 0)
        3. Client detects HUP
        4. Client reconnects to same port (now closed)
        5. Should get connection refused (ERR/HUP), not OUT

        Current bug: The reconnect gets G_IO_OUT with error 0 instead of
        connection refused. This is because:
        - FD_WRITE optimization in prepare() calls WSASetEvent()
        - Synthesis block sets ever_writable=TRUE prematurely
        - "Regardless" block synthesizes OUT before FD_CONNECT delivers error
        """
        # Phase 1: Connect to server
        server, port = create_listening_server()
        print(f"\nServer listening on port {port}")

        client = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
        client.connect(('127.0.0.1', port))
        print("Client connected")

        peer, _ = server.accept()
        print("Server accepted connection")

        client.setblocking(False)
        peer.setblocking(False)

        loop = GLib.MainLoop()
        result = {"phase": 1, "hup": False, "connect_error": None}
        start = time.time()

        def on_event_phase1(channel, condition):
            if condition & GLib.IOCondition.HUP:
                result["hup"] = True
                result["phase1_elapsed"] = time.time() - start
                print(f"  Phase 1: Got HUP after {result['phase1_elapsed']:.2f}s")

                # Close server (so port is no longer listening)
                server.close()
                print("  Server closed (port no longer listening)")

                # Start phase 2: reconnect to closed port
                result["phase"] = 2
                result["phase2_start"] = time.time()

                # Create new client socket for reconnect
                client2 = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
                client2.setblocking(False)

                # Try to connect (should fail with WSAECONNREFUSED)
                try:
                    client2.connect(('127.0.0.1', port))
                except BlockingIOError:
                    pass  # Expected for non-blocking

                # Watch for connect result
                if sys.platform == 'win32':
                    channel2 = GLib.IOChannel.win32_new_socket(client2.fileno())
                else:
                    channel2 = GLib.IOChannel.unix_new(client2.fileno())

                GLib.io_add_watch(channel2, GLib.IOCondition.OUT | GLib.IOCondition.ERR | GLib.IOCondition.HUP,
                                 on_event_phase2)
                result["client2"] = client2
                return False
            return True

        def on_event_phase2(channel, condition):
            result["phase2_elapsed"] = time.time() - result["phase2_start"]
            result["phase2_condition"] = condition
            print(f"  Phase 2: Got condition {condition} after {result['phase2_elapsed']:.2f}s")

            if condition & GLib.IOCondition.OUT:
                # Socket became writable - might be connected or error
                # Try to get socket error
                try:
                    err = result["client2"].getsockopt(socket.SOL_SOCKET, socket.SO_ERROR)
                    print(f"    Socket error code: {err}")
                    if err == 0:
                        result["connect_error"] = "Connected (unexpected!)"
                    else:
                        result["connect_error"] = f"Error {err}"
                except Exception as e:
                    result["connect_error"] = str(e)

            if condition & (GLib.IOCondition.HUP | GLib.IOCondition.ERR):
                result["got_error"] = True

            loop.quit()
            return False

        def on_timeout():
            result["timeout"] = True
            result["elapsed"] = time.time() - start
            loop.quit()
            return False

        # Start phase 1: wait for server to close
        if sys.platform == 'win32':
            channel = GLib.IOChannel.win32_new_socket(client.fileno())
        else:
            channel = GLib.IOChannel.unix_new(client.fileno())

        GLib.io_add_watch(channel, GLib.IOCondition.IN | GLib.IOCondition.HUP, on_event_phase1)
        GLib.timeout_add_seconds(TIMEOUT_SECONDS, on_timeout)

        # Close peer to trigger HUP
        time.sleep(0.1)
        peer.close()
        print("Peer closed connection")

        loop.run()

        # Cleanup
        client.close()
        if "client2" in result:
            result["client2"].close()

        # Check results
        print("\n=== Results ===")
        print(f"Phase 1 HUP: {result.get('hup', False)}")
        print(f"Phase 2 condition: {result.get('phase2_condition', 'N/A')}")
        print(f"Connect error: {result.get('connect_error', 'N/A')}")
        print(f"Got error flag: {result.get('got_error', False)}")

        assert result.get("hup"), "Phase 1: Never got HUP"
        assert result.get("phase") == 2, "Never reached phase 2"
        assert result.get("connect_error"), "Phase 2: No connection result"

        # On Windows, connection refused should manifest as ERR or HUP
        assert result.get("got_error"), \
            f"Reconnect got OUT instead of ERR/HUP (condition={result.get('phase2_condition')})"


if __name__ == '__main__':
    print("=" * 70)
    print("GLib Windows Socket Event Delivery Bug Tests")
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
