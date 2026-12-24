# SPDX-License-Identifier: MIT
# a web server and its clients in one program
import http.client, http.server, json, threading, time, urllib.request


class Handler(http.server.BaseHTTPRequestHandler):
    def answer(self, data):
        self.send_response(200)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        time.sleep(.1)
        self.answer(json.dumps({"path": self.path}).encode())

    def do_POST(self):
        self.answer(self.rfile.read(int(self.headers["Content-Length"]))[::-1])

    def log_message(self, *args):
        pass


class Server(http.server.ThreadingHTTPServer):
    request_queue_size = 64


with Server(("127.0.0.1", 0), Handler) as server:
    threading.Thread(target=server.serve_forever, args=(.05,), daemon=True).start()
    port, got = server.server_address[1], {}

    def get(n):
        with urllib.request.urlopen(f"http://127.0.0.1:{port}/{n}", timeout=20) as r:
            got[n] = json.load(r)["path"]

    def post(n):
        c = http.client.HTTPConnection("127.0.0.1", port, timeout=20)
        body = bytes([65 + n]) * 200000 + b"end"
        c.request("POST", "/", body)
        got[n] = c.getresponse().read() == body[::-1]
        c.close()

    for job, count in (get, 10), (post, 7):
        got.clear()
        start = time.time()
        threads = [threading.Thread(target=job, args=(n,)) for n in range(count)]
        for t in threads:
            t.start()
        for t in threads:
            t.join()
        print(sorted(got.items()), time.time() - start < 12)
    server.shutdown()
