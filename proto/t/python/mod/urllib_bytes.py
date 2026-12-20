# SPDX-License-Identifier: MIT
from urllib.parse import quote_from_bytes
print(quote_from_bytes(b"a/b c\xff"), quote_from_bytes(b"a:b", safe=b":"))
