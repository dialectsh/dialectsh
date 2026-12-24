# SPDX-License-Identifier: MIT
# Hosts, ports and user names of malformed addresses, and joining, as CPython.
import urllib.parse as parse


def show(f, *args):
    try:
        return repr(f(*args))
    except ValueError as e:
        return f"ValueError {e}"


for net in ("u:.x:80", "h:80:90", "h:", "h", ":80", "h:0080", "h:65535", "h:65536", "h:99999999999999999999", "h:+1",
            "h:8 0", "h:٣", "a:b:c@d@e:f:80", "@h:1", ":@h", "u@", "[::1]:443", "[::1]", "[::1]x:1", "x[::1]:1",
            "[::1", "::1]", "[1.2.3.4]:1", "[v1.a]:7", "[vx.a]", "[fe80::1%EtH0]:5", "U@HoSt%Ab:5", "h]:1[", "u]@h"):
    try:
        u = parse.urlsplit("http://" + net + "/p")
    except ValueError as e:
        print(net, "ValueError", e)
        continue
    print(net, repr(u.netloc), [u.username, u.password, u.hostname], show(lambda: u.port))
    b = parse.urlsplit(b"http://" + net.encode() + b"/p") if net.isascii() else None
    if b:
        print("  ", [b.username, b.password, b.hostname], show(lambda: b.port))
for url in ("javascript:a;b", "http://h/a;x/b;y;z", "tel:1;ext=2", "x;/y"):
    print(parse.urlparse(url))
base = "http://a/b/c;d?q#f"
for url in ("x:y", "g;x=1/../y", ";", "/a//b/../c", "p//q/./r", "../../../g", "?", "#z", "//h", "..", "g;"):
    print(url, parse.urljoin(base, url), parse.urljoin("mailto:a@b", url), parse.urljoin("file:///e", url))
print(parse.urlunsplit(("redis", "", "/0", "", "")))
parse.uses_netloc.append("redis")
parse.uses_relative.append("redis")
print(parse.urlunsplit(("redis", "", "/0", "", "")), parse.urljoin("redis://h/1", "2"))
print(parse.urldefrag("HTTP:/a;#x"), parse.urldefrag("HTTP:/a;"))
