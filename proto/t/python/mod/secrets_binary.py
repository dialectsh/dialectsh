# SPDX-License-Identifier: MIT
import secrets as s
print(len(s.token_bytes()), len(s.token_hex(nbytes=7)), len(s.token_urlsafe(11)))
print(s.token_bytes(0), s.choice('x'), s.randbelow(1), 0 <= s.randbelow(2**90) < 2**90)
try:
    s.randbelow(0)
except ValueError as e:
    print(e)
