# SPDX-License-Identifier: MIT
it = iter("α🐍z")
it.__setstate__(1)
print(next(it), it.__reduce__()[2])
it.__setstate__(-1)
print(list(it))
it.__setstate__(0)
print(list(it))
