# SPDX-License-Identifier: MIT
from collections import Counter
c = Counter()
del c["missing"]
c.update(label=None)
print(c["label"])
try:
    c.update([], [])
except TypeError:
    print("extra")
