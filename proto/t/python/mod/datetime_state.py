# SPDX-License-Identifier: MIT
from datetime import datetime, time, date
for x in (datetime(2025, 6, 3, 5, fold=1), time(4, fold=1)):
    cls, args = x.__reduce_ex__(4)
    print(cls(*args).fold)
    try:
        cls(*args, "UTC")
    except TypeError as e:
        print(e)
print(date(b"\x27\x10\x02\x01").year)
