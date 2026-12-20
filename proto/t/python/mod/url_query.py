# SPDX-License-Identifier: MIT
from urllib.parse import parse_qs, parse_qsl
print(parse_qs('k=1&k=a+b&x=%C3%A9'))
print(parse_qsl(b'a=;b', True, separator=';'))
