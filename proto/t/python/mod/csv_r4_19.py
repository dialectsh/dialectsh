# SPDX-License-Identifier: MIT
import csv, io
f = io.StringIO()
try: csv.writer(f).writerow(["x"], 1)
except TypeError: pass
print(repr(f.getvalue()))
