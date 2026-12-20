# SPDX-License-Identifier: MIT
import http.client
from urllib.request import Request
from urllib.error import URLError, HTTPError
print(issubclass(HTTPError, URLError), issubclass(URLError, OSError))
print(issubclass(http.client.HTTPException, Exception))
for req in [Request('http://localhost'), Request('http://localhost', data=b'x'),
            Request('http://localhost', data=b'', method='PATCH')]:
    print(req.full_url, req.get_method(), req.data)
