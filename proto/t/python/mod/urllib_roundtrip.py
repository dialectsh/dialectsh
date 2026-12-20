# SPDX-License-Identifier: MIT
from urllib.parse import urlsplit, urljoin

for url in ('http:part', 'file:tmp/file', '////dir/file', 'scheme:////path'):
    print(urlsplit(url).geturl())
print(urljoin('http://a/b/c', urlsplit('http:d').geturl()))
print(urlsplit('path', '\tftp ').scheme)
