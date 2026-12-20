# SPDX-License-Identifier: MIT
from io import StringIO

for text in ("  first  \n\t \nlast\n", "é\n  a\n\u2003b\u2003\n", "\x1cname\x1f\n"):
    for line in StringIO(text):
        print(len(line), repr(line.strip()), len(line.strip()), repr(line.strip(" a")))
        print(repr(line.lstrip()), repr(line.rstrip()), len("🌊"))
