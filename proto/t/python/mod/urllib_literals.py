# SPDX-License-Identifier: MIT
from urllib.parse import urlsplit

print(urlsplit('http://[FE80::1%Zone]').hostname)
for url in ('http://[abc]', 'http://[::1', 'http://[127.0.0.1]', 'http://host:foo'):
    try:
        print(urlsplit(url).port)
    except ValueError:
        print('invalid')
