# SPDX-License-Identifier: MIT
# A recv blocked in one thread wakes when another sends; the order of events is fixed by the waits
import socket, threading, time
a = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
a.bind(("127.0.0.1", 0))
b = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
got = []
def reader():
    got.append(a.recv(10))
t = threading.Thread(target=reader)
t.start()
time.sleep(0.1)
print("before", got)
b.sendto(b"wake", a.getsockname())
t.join(5)
print("after", got, t.is_alive())
def writer():
    time.sleep(0.1)
    b.sendto(b"main", a.getsockname())
w = threading.Thread(target=writer)
w.start()
start = time.monotonic()
print(a.recv(10), time.monotonic() - start < 2)
w.join()
a.close()
b.close()
