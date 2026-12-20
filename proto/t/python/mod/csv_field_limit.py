# SPDX-License-Identifier: MIT
import csv
old = csv.field_size_limit(2)
print(csv.field_size_limit(), next(csv.reader(["éé,z"])))
try:
    next(csv.reader(['"a\n', 'b"'] ))
except csv.Error as e:
    print(e)
print(csv.field_size_limit(old))
