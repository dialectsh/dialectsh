# SPDX-License-Identifier: MIT
def values():
    print("source")
    return [1, 2]


def element(x):
    print("element", x)
    return 2 * x


it = (element(i) for i in values())
print("created")
print(next(it), list(it))


def key(row):
    print(row[0])
    return row[1]


rows = [("a", 1), ("b", 2), ("c", 1), ("d", 2)]
print(sorted(rows, key=key, reverse=True))
print(min(rows, key=key), max(rows, key=key))


class Broken:
    def __str__(self):
        raise ValueError


try:
    print("written", Broken(), "missing", sep="|", end="!")
except ValueError:
    print("failed")
