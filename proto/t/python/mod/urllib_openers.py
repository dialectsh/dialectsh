# SPDX-License-Identifier: MIT
from urllib.request import Request, build_opener, ProxyHandler, HTTPCookieProcessor
from urllib.parse import urlparse, urljoin
from urllib.error import HTTPError, URLError
from io import BytesIO

for s in ('https://alice:pwd@Example.org:1234/a/b;p?t=hello#hi', 'http://[::1]:8000/path'):
    u = urlparse(s)
    print(u, u.hostname, u.port, u.username, u.password, u.geturl())
    print(urljoin(s, '../test?a=2'))
r = Request('https://Example.org:80/a?x=3#abc', headers={'X-TEST': '1', 'User-Agent': 'foo'})
print(r.type, r.host, r.selector, r.origin_req_host, r.header_items(), r.get_header('X-test'))
r.data = b"hello"
print(r.get_method(), r.data)
print(type(build_opener(ProxyHandler({}), HTTPCookieProcessor())).__name__)
e = HTTPError(r.full_url, 400, "Bad Request", {}, BytesIO(b"bad"))
print(e.code, e.reason, e.read(), str(e))
print(str(URLError("refused")))
