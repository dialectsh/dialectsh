# SPDX-License-Identifier: MIT
import pickle
for stream in [b"cfoo\n\xff\n.", b"\x8c\x01\xff.", b"S'a\\'\n."]:
    try:
        pickle.loads(stream)
    except Exception as e:
        print(type(e).__name__)
print(ascii(pickle.loads(b"\x8c\x03\xed\xa0\x80.")))
