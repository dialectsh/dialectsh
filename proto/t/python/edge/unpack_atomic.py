# SPDX-License-Identifier: MIT
def values():
    yield [1, 2]
    yield 3
    yield 4
    yield [5, 6]


(a, b), *middle, (c, d) = values()
print(a)
print(b)
print(middle)
print(c)
print(d)

a = "untouched"
try:
    a, b = [1]
except ValueError:
    print(a)
