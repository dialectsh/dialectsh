# SPDX-License-Identifier: MIT
from datetime import datetime
class Stamp(datetime):
    def __new__(cls, *args, **kw):
        obj = super().__new__(cls, *args, **kw)
        obj.called = True
        return obj

for x in (Stamp.fromordinal(10), Stamp.fromisoformat("2011-02-03"), Stamp(2000, 1, 2).replace(day=5)):
    print(type(x).__name__, x.called, x.day)
