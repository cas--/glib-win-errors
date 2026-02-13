import sys, threading, traceback, time

def monitor():
    time.sleep(3)
    with open('stack_trace.txt', 'w') as f:
        for thread_id, frame in sys._current_frames().items():
            f.write(f"\n{'='*60}\nThread {thread_id}:\n")
            traceback.print_stack(frame, file=f)
    sys.exit(1)

threading.Thread(target=monitor, daemon=True).start()
from twisted.internet import gireactor
reactor = gireactor.install()
print("SUCCESS")
