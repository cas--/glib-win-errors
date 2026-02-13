import sys

print("Step 1: Importing...", flush=True)
from twisted.internet import gireactor

print("Step 2: Installing reactor...", flush=True)
reactor = gireactor.install()

print("Step 3: Reactor installed:", reactor, flush=True)
reactor.callLater(0.1, reactor.stop)

print("Step 4: Starting reactor...", flush=True)
reactor.run()

print("Step 5: Reactor stopped successfully!", flush=True)
