# SPDX-License-Identifier: MIT
from urllib.parse import urljoin, urlsplit
print(urljoin(b'https://example.org/a/b', b'../c/.'))
print(urlsplit(' \thtt\nps://example.org/').geturl())
print(urlsplit('file:///x').geturl())
