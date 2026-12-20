# SPDX-License-Identifier: MIT
from urllib.parse import urlparse, urlsplit, urldefrag
for f in urlparse, urlsplit, urldefrag:
    obj = f(b'https://User@EXAMPLE.org/x#t')
    print(type(obj).__name__, obj.geturl(), obj.decode().encode() == obj)
print(urlparse(b'https://User@EXAMPLE.org/x').hostname)
