#!/usr/bin/env python
"""Simple TCP echo test to check if writer flushing works."""
from twisted.internet import gireactor
reactor = gireactor.install()

from twisted.internet import protocol, reactor as r

class Echo(protocol.Protocol):
    def dataReceived(self, data):
        print(f"Server received: {data!r}")
        self.transport.write(data)

class EchoClient(protocol.Protocol):
    def connectionMade(self):
        print("Client connected, sending data...")
        self.transport.write(b"Hello, world!")

    def dataReceived(self, data):
        print(f"Client received: {data!r}")
        r.stop()

factory = protocol.ServerFactory()
factory.protocol = Echo

r.listenTCP(8007, factory)
print("Server listening on port 8007")

client_factory = protocol.ClientFactory()
client_factory.protocol = EchoClient
r.connectTCP("127.0.0.1", 8007, client_factory)
print("Client connecting...")

r.callLater(5, lambda: (print("TIMEOUT - test failed!"), r.stop()))
r.run()
print("Test completed!")
