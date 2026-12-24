# SPDX-License-Identifier: MIT
# Under a policy every socket is refused, the TCP client too; without one the closed port refuses the connection.
import http.client
import socket
import urllib.error
import urllib.request
def call(what, f):
    try:
        f()
        print(what, "done")
    except urllib.error.URLError as e:
        print(what, type(e).__name__, type(e.reason).__name__, e.reason.errno)
    except OSError as e:
        print(what, type(e).__name__, e)
where = ("127.0.0.1", 1)
call("connect", lambda: socket.socket().connect(where))
call("create_connection", lambda: socket.create_connection(where, 5))
call("http.client", lambda: http.client.HTTPConnection(*where).request("GET", "/"))
call("urllib", lambda: urllib.request.urlopen("http://127.0.0.1:1/"))
call("bind", lambda: socket.socket().bind(("127.0.0.1", 0)))
