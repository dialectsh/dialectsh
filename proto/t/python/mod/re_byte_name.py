# SPDX-License-Identifier: MIT
import re
for p in (b"(?P<\xc3\xa9>.)", b"(?P<a\xff>.)"):
    try:
        re.compile(p)
    except re.error as e:
        print(e.msg, e.pos)
