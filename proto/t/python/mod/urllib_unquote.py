# SPDX-License-Identifier: MIT
from urllib.parse import parse_qsl, unquote, unquote_to_bytes

print(parse_qsl('q=Ł%E9', encoding='latin-1'))
print(parse_qsl(memoryview(b'q=%FF+a')))
print(unquote('%ff'), unquote_to_bytes('é%FF'))
