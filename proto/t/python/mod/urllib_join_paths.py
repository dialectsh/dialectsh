# SPDX-License-Identifier: MIT
from urllib.parse import urldefrag, urljoin

for base, url in [("http://h/a/b;p?q#f", "c"), ("http://h/a/b;p?q#f", ";x"), ("http://h/a/b;p?q#f", "?y"), ("http://h/a/b;p?q#f", ""), ("http://h/a/b;p?q#f", "#z"),
                  ("http://h/a/b", "..;p"), ("/a//b/c", "d"), ("//h", "x/../y"), ("/ /x", "../y"), (";p", "x"), ("#f", "x"), ("a/b", "../../c"),
                  ("a", "."), ("/a/b/", ".."), ("http://h", "a//b"), ("http://h/a", "/b//c/../d"), ("mailto:x", "c"), ("ftp://h/a", "b;type=i"),
                  ("x:a/b", "c"), ("http://h/a", "ftp:b"), ("http://h/a/", "b;"), ("/a", "//h2/b")]:
    print(base, url, urljoin(base, url))
for url in ["a#b", "a#", "a;#b", "a;p#b", "?#b", "//#b", " a#b", "http://h#x#y", "a;b/c;#d", "a"]:
    print(repr(url), urldefrag(url))
