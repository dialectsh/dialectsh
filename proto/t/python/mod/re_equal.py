# SPDX-License-Identifier: MIT
import re

for text in ("abc", b"abc"):
    first = re.compile(text)
    re.purge()
    other = re.compile(text)
    print(first == other, hash(first) == hash(other), first != re.compile(text, re.I))
