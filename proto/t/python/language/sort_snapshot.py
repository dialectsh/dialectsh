# SPDX-License-Identifier: MIT
items = [2, 1]


def key(item):
    items.clear()
    return item


print(sorted(items, key=key), items)


def source():
    for value in (3, 1, 2):
        print("input", value)
        yield value


def score(value):
    print("key", value)
    return value % 2


print(sorted(source(), key=score, reverse=True))
try:
    sorted(source(), reverse="yes")
except TypeError:
    print("invalid reverse")
