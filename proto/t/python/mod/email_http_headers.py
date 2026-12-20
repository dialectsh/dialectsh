# SPDX-License-Identifier: MIT
from http.client import parse_headers
from io import BytesIO

msg = parse_headers(BytesIO(b'X: first\r\nX: next\r\n more\r\n\r\n'))
print(msg.get_all('x'), repr(msg.get_payload()))
