"""Test FD_CLOSE delivery in GLib on Windows.

Creates a connected socket pair, closes the remote end, and checks
whether GLib delivers G_IO_HUP to the local end.
"""
import os
import sys
import socket
import time

os.environ["G_WIN32_DEBUG"] = "1"

import gi
gi.require_version('GLib', '2.0')
from gi.repository import GLib


def create_connected_pair():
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
    if sys.platform == 'win32':
        return GLib.IOChannel.win32_new_socket(fd)
    return fd


def test_basic_hup():
    """Test 1: Close remote, expect G_IO_HUP on local."""
    print("=== Test 1: Basic FD_CLOSE delivery ===")
    client, peer = create_connected_pair()
    loop = GLib.MainLoop()
    result = {"hup": False, "conditions": []}

    def on_event(fd, condition):
        result["conditions"].append(condition)
        print(f"  Callback: condition={condition} (HUP={bool(condition & GLib.IOCondition.HUP)})")
        if condition & GLib.IOCondition.HUP:
            result["hup"] = True
            loop.quit()
            return False
        return True

    def on_timeout():
        print("  TIMEOUT - G_IO_HUP never delivered")
        loop.quit()
        return False

    target = make_watch_target(client.fileno())
    GLib.io_add_watch(target, GLib.IOCondition.IN | GLib.IOCondition.HUP, on_event)
    GLib.timeout_add_seconds(5, on_timeout)

    # Close remote end after 100ms
    def close_remote():
        print(f"  Closing remote end (peer fd={peer.fileno()})")
        peer.close()
        return False

    GLib.timeout_add(100, close_remote)

    loop.run()
    client.close()

    if result["hup"]:
        print("  PASS: G_IO_HUP delivered\n")
    else:
        print("  FAIL: G_IO_HUP never delivered\n")
    return result["hup"]


def test_hup_after_reregistration():
    """Test 2: Re-register watch, then close remote, expect G_IO_HUP."""
    print("=== Test 2: FD_CLOSE after watch re-registration ===")
    client, peer = create_connected_pair()
    loop = GLib.MainLoop()
    result = {"hup": False}
    watch_id = {"value": None}
    phase = {"value": 1}

    def on_event(fd, condition):
        print(f"  Phase {phase['value']}: condition={condition}")

        if phase["value"] == 1:
            # Phase 1: got initial OUT, now re-register for IN|HUP
            if watch_id["value"]:
                GLib.source_remove(watch_id["value"])
            phase["value"] = 2
            target = make_watch_target(client.fileno())
            watch_id["value"] = GLib.io_add_watch(
                target, GLib.IOCondition.IN | GLib.IOCondition.HUP, on_event)
            # Close remote after re-registration
            print(f"  Re-registered, closing remote end")
            peer.close()
            return False

        elif phase["value"] == 2:
            if condition & GLib.IOCondition.HUP:
                result["hup"] = True
                loop.quit()
                return False
            return True

        return False

    def on_timeout():
        print("  TIMEOUT - G_IO_HUP never delivered after re-registration")
        loop.quit()
        return False

    # Start with OUT watch to trigger phase 1
    target = make_watch_target(client.fileno())
    watch_id["value"] = GLib.io_add_watch(target, GLib.IOCondition.OUT, on_event)
    GLib.timeout_add_seconds(5, on_timeout)

    loop.run()
    client.close()

    if result["hup"]:
        print("  PASS: G_IO_HUP delivered after re-registration\n")
    else:
        print("  FAIL: G_IO_HUP never delivered after re-registration\n")
    return result["hup"]


if __name__ == "__main__":
    print(f"Platform: {sys.platform}")
    print(f"GLib: {GLib.MAJOR_VERSION}.{GLib.MINOR_VERSION}.{GLib.MICRO_VERSION}")
    print()

    r1 = test_basic_hup()
    r2 = test_hup_after_reregistration()

    print("=" * 40)
    print(f"Test 1 (basic HUP):          {'PASS' if r1 else 'FAIL'}")
    print(f"Test 2 (HUP after re-reg):   {'PASS' if r2 else 'FAIL'}")

    sys.exit(0 if (r1 and r2) else 1)
