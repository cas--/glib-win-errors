import sys
import os

# Enable GLib debug output
os.environ['G_MESSAGES_DEBUG'] = 'all'

print("=" * 60, flush=True)
print("DEBUG: Starting reactor test", flush=True)
print("=" * 60, flush=True)

print("\nStep 1: Importing gireactor...", flush=True)
try:
    from twisted.internet import gireactor
    print("  -> Import successful", flush=True)
except Exception as e:
    print(f"  -> Import FAILED: {e}", flush=True)
    sys.exit(1)

print("\nStep 2: Calling gireactor.install()...", flush=True)
print("  -> About to call install()", flush=True)
sys.stdout.flush()

try:
    # Add a timeout mechanism
    import signal

    def timeout_handler(signum, frame):
        print("\n  -> TIMEOUT during install()!", flush=True)
        print("  -> Reactor installation hung", flush=True)
        sys.exit(1)

    # Windows doesn't have SIGALRM, so just call directly
    print("  -> Calling reactor = gireactor.install()", flush=True)
    sys.stdout.flush()

    reactor = gireactor.install()

    print(f"  -> Install returned: {reactor}", flush=True)
    print(f"  -> Reactor type: {type(reactor)}", flush=True)

except Exception as e:
    print(f"  -> Install FAILED with exception: {e}", flush=True)
    import traceback
    traceback.print_exc()
    sys.exit(1)

print("\nStep 3: Reactor installed successfully!", flush=True)
print(f"  -> Reactor: {reactor}", flush=True)

print("\nStep 4: Scheduling stop...", flush=True)
reactor.callLater(0.1, reactor.stop)
print("  -> Stop scheduled", flush=True)

print("\nStep 5: Starting reactor...", flush=True)
try:
    reactor.run()
    print("  -> Reactor stopped normally", flush=True)
except Exception as e:
    print(f"  -> Run FAILED: {e}", flush=True)
    import traceback
    traceback.print_exc()
    sys.exit(1)

print("\n" + "=" * 60, flush=True)
print("SUCCESS: All steps completed!", flush=True)
print("=" * 60, flush=True)
