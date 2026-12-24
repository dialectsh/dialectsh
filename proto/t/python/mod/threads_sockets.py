# SPDX-License-Identifier: MIT
# a server with a thread for each client, in the program of its clients: TCP and Unix sockets
import os, socket, tempfile, threading, time

start = time.time()
lock, served = threading.Lock(), []


def client_of(c):
    with c, c.makefile("rb") as r:
        for line in r:
            c.sendall(line.strip()[::-1] + b"\n")
            with lock:
                served.append(line)


def serve(listener, count):
    threads = []
    for _ in range(count):
        c, _ = listener.accept()
        threads.append(threading.Thread(target=client_of, args=(c,)))
        threads[-1].start()
    for t in threads:
        t.join()


def client(family, address, n, answers):
    with socket.socket(family, socket.SOCK_STREAM) as s:
        s.settimeout(10)
        s.connect(address)
        with s.makefile("rb") as r:
            for i in range(20):
                s.sendall(b"%d-%d\n" % (n, i))
                answers[n, i] = r.readline() == (b"%d-%d" % (n, i))[::-1] + b"\n"
        s.shutdown(socket.SHUT_WR)


d = tempfile.mkdtemp()
for family, address in (socket.AF_INET, ("127.0.0.1", 0)), (socket.AF_UNIX, d + "/s"):
    listener = socket.socket(family, socket.SOCK_STREAM)
    listener.bind(address)
    listener.listen(16)
    answers = {}
    server = threading.Thread(target=serve, args=(listener, 8))
    server.start()
    clients = [threading.Thread(target=client, args=(family, listener.getsockname(), n, answers)) for n in range(8)]
    for t in clients:
        t.start()
    for t in clients:
        t.join()
    server.join()
    listener.close()
    print("unix" if family == socket.AF_UNIX else "tcp", len(answers), all(answers.values()))
print(len(served), len(set(served)))
os.unlink(d + "/s")
os.rmdir(d)
print(time.time() - start < 12)
