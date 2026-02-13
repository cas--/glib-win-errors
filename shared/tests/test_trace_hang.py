import sys
import threading
import traceback
import time

print("Installing reactor with thread monitoring...", flush=True)

# Start a thread that will print stack traces
def monitor():
    time.sleep(3)  # Wait 3 seconds
    print("\n" + "="*60, flush=True)
    print("HANG DETECTED - Dumping stack traces:", flush=True)
    print("="*60, flush=True)

    for thread_id, frame in sys._current_frames().items():
        print(f"\nThread {thread_id}:", flush=True)
        traceback.print_stack(frame)

    print("="*60, flush=True)
    sys.exit(1)

monitor_thread = threading.Thread(target=monitor, daemon=True)
monitor_thread.start()

print("Importing gireactor...", flush=True)
from twisted.internet import gireactor

print("Calling install()...", flush=True)
reactor = gireactor.install()

print(f"SUCCESS! Reactor installed: {reactor}", flush=True)
