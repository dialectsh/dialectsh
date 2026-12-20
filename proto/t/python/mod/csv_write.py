# SPDX-License-Identifier: MIT
import csv, io
f = io.StringIO()
w = csv.writer(f)
print(w.writerow(['a,b', 'c"d', 42, None]))
w.writerows([[''], [], ['a\nb']])
csv.writer(f, lineterminator='\n').writerow([False])
print(repr(f.getvalue()))
