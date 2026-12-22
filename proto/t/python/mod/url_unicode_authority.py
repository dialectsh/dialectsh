# SPDX-License-Identifier: MIT
import sys
from urllib.parse import urlsplit
print(sys.maxunicode, urlsplit('https://café:8000/a').hostname)
try:
    urlsplit('https://a＠b/')
except ValueError as exc:
    print(exc)
