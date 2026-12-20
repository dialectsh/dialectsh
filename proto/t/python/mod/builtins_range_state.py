# SPDX-License-Identifier: MIT
r = range(2, 11, 3)
print(r.__eq__(range(2, 10, 3)), r.__lt__(r), r.__reduce__()[1])
for it in (iter(r), reversed(r)):
    next(it)
    print(list(it.__reduce__()[1][0]))
