import socket
from gi.repository import GLib

print("Testing GLib io_add_watch on a socket...", flush=True)

print("\n1. Creating socket pair (like _SocketWaker)...", flush=True)
client = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as server:
    server.bind(("127.0.0.1", 0))
    server.listen(1)
    client.connect(server.getsockname())
    reader, _ = server.accept()

client.setblocking(False)
reader.setblocking(False)
print(f"   Created: reader fd={reader.fileno()}, client fd={client.fileno()}", flush=True)

print("\n2. Creating IOChannel for reader socket...", flush=True)
channel = GLib.IOChannel.win32_new_socket(reader.fileno())
print(f"   IOChannel created: {channel}", flush=True)

print("\n3. Adding watch with io_add_watch...", flush=True)
called = []

def callback(channel, condition):
    print(f"   Callback called! condition={condition}", flush=True)
    called.append(True)
    return True  # Keep watching

try:
    watch_id = GLib.io_add_watch(
        channel,
        GLib.PRIORITY_DEFAULT,
        GLib.IOCondition.IN | GLib.IOCondition.HUP | GLib.IOCondition.ERR,
        callback
    )
    print(f"   Watch added: id={watch_id}", flush=True)
except Exception as e:
    print(f"   FAILED: {e}", flush=True)
    import traceback
    traceback.print_exc()
    import sys
    sys.exit(1)

print("\n4. Creating main loop...", flush=True)
loop = GLib.MainLoop()

print("\n5. Scheduling timeout to write data and quit...", flush=True)
def timeout():
    print("   Timeout: writing byte to trigger read event...", flush=True)
    try:
        client.send(b'X')
        print("   Byte sent", flush=True)
    except Exception as e:
        print(f"   Send failed: {e}", flush=True)

    GLib.timeout_add(100, lambda: (loop.quit(), False)[1])
    return False

GLib.timeout_add(50, timeout)
print("   Timeout scheduled", flush=True)

print("\n6. Running main loop (max 2 seconds)...", flush=True)
GLib.timeout_add(2000, lambda: (print("   2s timeout - quitting", flush=True), loop.quit(), False)[2])

loop.run()

if called:
    print("\n   SUCCESS: Callback was called!", flush=True)
else:
    print("\n   WARNING: Callback was NOT called", flush=True)

GLib.source_remove(watch_id)
reader.close()
client.close()

print("\nDone!", flush=True)
