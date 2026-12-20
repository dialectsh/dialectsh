# SPDX-License-Identifier: MIT
import csv, io
f = io.StringIO()
from decimal import Decimal
csv.writer(f, quoting=csv.QUOTE_NONNUMERIC).writerow([Decimal("1.2")])
print(repr(f.getvalue()))
