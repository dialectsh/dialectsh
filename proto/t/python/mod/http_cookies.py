# SPDX-License-Identifier: MIT
from http.cookies import SimpleCookie
from http.cookiejar import MozillaCookieJar, CookieJar
from urllib.request import Request
from email import message_from_string
import tempfile
import os

c = SimpleCookie('foo=bar; Path=/; HttpOnly; n="a b"')
print(c["foo"].value, c["foo"]["path"], c["n"].value)
c["n"]["secure"] = True
print(c.output(sep=" | "))

class Reply:
    def info(self):
        return message_from_string("Set-Cookie: sid=ok; Path=/a\nSet-Cookie: token=value; Secure\n")

jar = MozillaCookieJar()
jar.extract_cookies(Reply(), Request("http://example.org/a/one"))
for path in ["http://example.org/a", "https://example.org/a/two", "http://example.org/ab"]:
    req = Request(path)
    jar.add_cookie_header(req)
    print(req.get_header("Cookie"))
with tempfile.TemporaryDirectory() as d:
    name = d + "/cookies"
    jar.save(name, ignore_discard=True)
    print(oct(os.stat(name).st_mode & 0o777))
    loaded = MozillaCookieJar(name)
    loaded.load(ignore_discard=True)
    print([(c.name, c.value, c.domain, c.path) for c in loaded])
