# SPDX-License-Identifier: MIT
# A call that waits for what another thread does: more data than a socket or a pipe holds, a child that waits for a
# reader, select. The other threads must run meanwhile
import http.client, http.server, os, select, socket, subprocess, sys, tempfile, threading, time

if len(sys.argv) == 1:
    # the HTTPS part needs a certificate, any will do as its server never answers; not every system has some
    some = os.path.join(os.path.dirname(os.path.abspath(__file__)), "../../fuzz/corpus/http/cert-pem")
    sys.exit(subprocess.run([sys.executable, __file__, "rest"], env={**os.environ, "SSL_CERT_FILE": some}).returncode)
big = bytes(range(251)) * 6000
def start(f, *a):
    t = threading.Thread(target=f, args=a, daemon=True)
    t.start()
    return t
def drain(read, out):
    while x := read(50000):
        out.append(x)
def report(what, out):
    print(what, b"".join(out) == big)
def later(f, *a):
    start(lambda: (time.sleep(.05), f(*a)))

a, b = socket.socketpair()
out = []
t = start(drain, b.recv, out)
a.sendall(big)
a.close()
t.join()
report("socketpair", out)

server = socket.create_server(("127.0.0.1", 0))
out = []
def serve():
    c, _ = server.accept()
    drain(c.recv, out)
    f = c.makefile("wb")
    f.write(big)
    f.close()
    c.close()
t = start(serve)
c = socket.create_connection(server.getsockname())
c.sendall(big)
c.shutdown(socket.SHUT_WR)
back = []
drain(c.recv, back)
t.join()
report("tcp there", out)
report("tcp back", back)

a, b = socket.socketpair()
a.settimeout(.1)
try:
    a.sendall(big)
except TimeoutError as e:
    print("TimeoutError", e)
a, b = socket.socketpair()
a.settimeout(5)
print("a part", 0 < a.send(big) < len(big))

def pipe(write, close, read):
    out = []
    t = start(drain, read, out)
    n = 0
    while n < len(big):
        n += write(big[n:])
    close()
    t.join()
    return out
i, o = os.pipe()
report("os.write", pipe(lambda d: os.write(o, d), lambda: os.close(o), lambda n: os.read(i, n)))
os.close(i)
i, o = os.pipe()
later(os.write, o, b"x")
print("os.read", os.read(i, 9))
later(os.write, o, b"y")
print("select", select.select([i], [], [], 5)[0] == [i], os.read(i, 9))
later(os.write, o, b"z")
p = select.poll()
p.register(i, select.POLLIN)
print("poll", p.poll(5000) == [(i, select.POLLIN)])

d = tempfile.mkdtemp()
os.mkfifo(d + "/fifo")
both = os.open(d + "/fifo", os.O_RDWR)  # (so that no open has to wait)
r, w = open(d + "/fifo", "rb"), open(d + "/fifo", "wb")
os.close(both)
report("fifo", pipe(w.write, w.close, r.read))
r.close()
os.unlink(d + "/fifo")
os.rmdir(d)

p = subprocess.Popen(["cat"], stdin=subprocess.PIPE, stdout=subprocess.PIPE)
report("child", pipe(p.stdin.write, p.stdin.close, p.stdout.read))
print(p.wait())
p = subprocess.Popen(["sh", "-c", "head -c 300000 /dev/zero; exit 3"], stdout=subprocess.PIPE)
out = []
t = start(drain, p.stdout.read, out)
print("wait", p.wait())
t.join()
print(sum(map(len, out)))
i, o = os.pipe()
start(lambda: (time.sleep(.05), os.write(o, b"input"), os.close(o)))
print("run", subprocess.run(["head", "-c", "5"], stdin=i, capture_output=True).stdout)

class Echo(http.server.BaseHTTPRequestHandler):
    def do_POST(self):
        data = self.rfile.read(int(self.headers["Content-Length"]))
        self.send_response(200)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)
    def log_message(*a):
        pass
web = http.server.HTTPServer(("127.0.0.1", 0), Echo)
start(web.serve_forever)
c = http.client.HTTPConnection("127.0.0.1", web.server_address[1])
c.request("POST", "/", big)
report("http", [c.getresponse().read()])
web.shutdown()

ticks = []
def tick():
    while len(ticks) < 1000:
        ticks.append(1)
        time.sleep(.01)
start(tick)
c = http.client.HTTPSConnection("127.0.0.1", server.getsockname()[1], timeout=.3)
try:
    c.request("GET", "/")
    c.getresponse()
except TimeoutError:
    print("https", len(ticks) > 5)
