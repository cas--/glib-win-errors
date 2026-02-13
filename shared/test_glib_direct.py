import sys

print("Testing GLib initialization directly...", flush=True)

print("\n1. Importing gi...", flush=True)
import gi
print(f"   gi version: {gi.__version__}", flush=True)

print("\n2. Requiring GLib 2.0...", flush=True)
gi.require_version('GLib', '2.0')
from gi.repository import GLib
print(f"   GLib version: {GLib.MAJOR_VERSION}.{GLib.MINOR_VERSION}.{GLib.MICRO_VERSION}", flush=True)

print("\n3. Creating GLib MainLoop...", flush=True)
try:
    loop = GLib.MainLoop()
    print(f"   MainLoop created: {loop}", flush=True)
except Exception as e:
    print(f"   FAILED: {e}", flush=True)
    sys.exit(1)

print("\n4. Creating IOChannel for a socket...", flush=True)
try:
    import socket
    sock = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    print(f"   Socket created: fd={sock.fileno()}", flush=True)

    # This is what Twisted does - create an IOChannel from a socket
    channel = GLib.IOChannel.win32_new_socket(sock.fileno())
    print(f"   IOChannel created: {channel}", flush=True)

    sock.close()
    print("   Socket closed", flush=True)

except Exception as e:
    print(f"   FAILED: {e}", flush=True)
    import traceback
    traceback.print_exc()
    sys.exit(1)

print("\n5. Testing GLib.timeout_add...", flush=True)
called = []

def timeout_callback():
    print("   Timeout callback called!", flush=True)
    called.append(True)
    loop.quit()
    return False

try:
    GLib.timeout_add(100, timeout_callback)
    print("   Timeout scheduled, running main loop...", flush=True)
    sys.stdout.flush()

    loop.run()

    if called:
        print("   Main loop ran successfully!", flush=True)
    else:
        print("   WARNING: Callback was not called", flush=True)

except Exception as e:
    print(f"   FAILED: {e}", flush=True)
    import traceback
    traceback.print_exc()
    sys.exit(1)

print("\n" + "="*60, flush=True)
print("SUCCESS: GLib works correctly!", flush=True)
print("="*60, flush=True)
