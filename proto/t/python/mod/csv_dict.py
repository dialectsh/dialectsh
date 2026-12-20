# SPDX-License-Identifier: MIT
import csv, io
rows = csv.DictReader(io.StringIO('x,y\n"a,b","c""d"\n\n1\n"2\n3",4,5\n'))
print(rows.fieldnames)
print(next(rows))
print(list(rows))
