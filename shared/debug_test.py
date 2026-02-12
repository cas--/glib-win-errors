"""Minimal debug test for GLib socket re-registration bug."""
import sys
import socket
import time

import gi
gi.require_version('GLib', '2.0')
from gi.repository import GLib

# Create connected socket pair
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

print(f"Socket fd: {client.fileno()}", flush=True)

loop = GLib.MainLoop()
phase = [1]
wid = [None]

def on_out(fd, cond):
    if phase[0] == 1:
        print("PHASE 1: OK - initial OUT event fired", flush=True)
        if wid[0]:
            GLib.source_remove(wid[0])
            wid[0] = None
        phase[0] = 2
        ch2 = GLib.IOChannel.win32_new_socket(client.fileno())
        wid[0] = GLib.io_add_watch(ch2, GLib.IO_OUT, on_out)
        print("PHASE 2: Re-registered, waiting...", flush=True)
        return False
    else:
        print("PHASE 2: OK - re-registered OUT event fired!", flush=True)
        loop.quit()
        return False

def timeout():
    print("TIMEOUT - Phase 2 event never fired", flush=True)
    loop.quit()
    return False

ch = GLib.IOChannel.win32_new_socket(client.fileno())
wid[0] = GLib.io_add_watch(ch, GLib.IO_OUT, on_out)
GLib.timeout_add(3000, timeout)

print("Starting main loop...", flush=True)
loop.run()
print("Done.", flush=True)

client.close()
peer.close()
