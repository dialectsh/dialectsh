# SPDX-License-Identifier: MIT
import csv, io
class Code(str):
    pass
f = io.StringIO()
csv.writer(f, quoting=csv.QUOTE_STRINGS).writerow([Code('001')])
print(next(csv.reader([f.getvalue()], quoting=csv.QUOTE_STRINGS)))
