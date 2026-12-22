# SPDX-License-Identifier: MIT
import codecs

class Name(str):
    pass

for fn, data in [(codecs.encode, ("é",)), (codecs.decode, (b"abc",)),
                 ("abc".encode, ()), (b"abc".decode, ()), (bytearray().decode, ())]:
    print(fn.__name__, fn(*data, encoding=Name("utf8")))
    for name, mode in [(None, False), ("missing", 42), ("ascii\0", None)]:
        try:
            fn(*data, name, errors=mode)
        except (ValueError, TypeError) as e:
            print(e)
