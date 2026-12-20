# SPDX-License-Identifier: MIT
import csv, io
s = io.StringIO()
w = csv.DictWriter(s, iter(['x','y']), restval='?', extrasaction='IGNORE')
print(w.writeheader())
w.writerows([{'x': 2, 'z': 1}, {'y': False}])
print(repr(s.getvalue()))
