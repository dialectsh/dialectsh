# SPDX-License-Identifier: MIT
import csv
class Lines:
    def __init__(self):
        self.items = iter([None, 'next,row'])
    def __iter__(self):
        return self
    def __next__(self):
        item = next(self.items)
        if item is None:
            raise OSError('interrupted')
        return item
reader = csv.reader(Lines())
try:
    next(reader)
except OSError as exc:
    print(exc)
print(next(reader))
