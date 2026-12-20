# SPDX-License-Identifier: MIT
import csv

rows = csv.DictReader(["a,b", "c,d"], iter(["x", "y"]))
print(rows.fieldnames, list(rows))
