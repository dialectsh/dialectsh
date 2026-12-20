# SPDX-License-Identifier: MIT
from json import JSONDecoder, JSONDecodeError
d = JSONDecoder()
a, b = d.decode('[{"shared key":1},{"shared key":2}]')
print(next(iter(a)) is next(iter(b)), d.memo)
try:
    d.raw_decode('{"a":')
except JSONDecodeError:
    print(d.memo)
