# SPDX-License-Identifier: MIT
import csv, io
target = io.StringIO()
for op in (lambda: csv.writer(None), lambda: csv.writer(target).writerow(None)):
    try:
        op()
    except (csv.Error, TypeError) as exc:
        print(type(exc).__name__, exc)
print(repr(target.getvalue()))
