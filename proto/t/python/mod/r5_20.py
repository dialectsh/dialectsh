# SPDX-License-Identifier: MIT
import json
try:
    print(json.loads(b'\xff\xfe1\x00'))
except Exception as e:
    print(type(e).__name__)
for data in (b'\0\0\0\x31', b'\x31\0\0\0', b'\0\x31', bytearray(b'1\0')):
    print(json.loads(data))
