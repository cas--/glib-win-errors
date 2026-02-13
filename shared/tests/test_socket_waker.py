import socket
import contextlib

print("Testing _SocketWaker socket pair creation...", flush=True)

print("\n1. Creating client socket...", flush=True)
client = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
client.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
client.settimeout(5)  # Add timeout
print("   Client created", flush=True)

print("\n2. Creating server socket...", flush=True)
server = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
server.bind(("127.0.0.1", 0))
port = server.getsockname()[1]
print(f"   Server bound to 127.0.0.1:{port}", flush=True)

print("\n3. Server listening...", flush=True)
server.listen(1)
print("   Server listening", flush=True)

print(f"\n4. Client connecting to {server.getsockname()}...", flush=True)
try:
    client.connect(server.getsockname())
    print("   Client connected!", flush=True)
except Exception as e:
    print(f"   FAILED TO CONNECT: {e}", flush=True)
    import traceback
    traceback.print_exc()
    server.close()
    client.close()
    import sys
    sys.exit(1)

print("\n5. Server accepting...", flush=True)
reader, clientaddr = server.accept()
print(f"   Accepted connection from {clientaddr}", flush=True)

print("\n6. Setting non-blocking...", flush=True)
client.setblocking(False)
reader.setblocking(False)
print("   Both sockets are non-blocking", flush=True)

server.close()
client.close()
reader.close()

print("\nSUCCESS: Socket waker initialization works!", flush=True)
