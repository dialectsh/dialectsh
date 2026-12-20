# SPDX-License-Identifier: MIT
import datetime as d, pickle
for x in (d.date(2001, 3, 5), d.time(5, 6, fold=1),
          d.datetime(2001, 3, 5, 6, 7, 8, 999999, d.UTC, fold=1)):
    print(x.__reduce__()[1][0])
    for proto in (2, 4):
        y = pickle.loads(pickle.dumps(x, proto))
        print(x == y, getattr(y, "fold", None))
try:
    d.date("2025", 1, 1)
except TypeError as exc:
    print(exc)
