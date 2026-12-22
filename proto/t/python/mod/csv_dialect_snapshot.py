# SPDX-License-Identifier: MIT
import csv, copy, pickle
d = csv.reader([], delimiter=';').dialect
print(isinstance(d, csv.Dialect))
for op in (copy.copy, pickle.dumps, lambda x: setattr(x, 'delimiter', ',')):
    try:
        op(d)
    except (AttributeError, TypeError) as exc:
        print(type(exc).__name__)
print(d.delimiter)
