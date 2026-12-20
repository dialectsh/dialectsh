# SPDX-License-Identifier: MIT
"""Conversions can replace the storage that an operation is about to access."""


class Clear:
    def __index__(self):
        items.clear()
        return 0


for action in ("delete", "read", "write"):
    items = [1]
    try:
        if action == "delete":
            del items[Clear()]
        elif action == "read":
            print(items[Clear()])
        else:
            items[Clear()] = 42
    except IndexError:
        print("index")
    print(items, len(items))


class Grow:
    def __index__(self):
        items.append(7)
        return -1


items = [1]
print(items[Grow()])
items[Grow()] = 4
print(items)
del items[Grow()]
print(items)
items.insert(Grow(), 8)
print(items.pop(Grow()), items)
print(items[Clear():])


def replace():
    items.clear()
    yield 11
    yield 12


items = [1, 2, 3, 4]
items[-2:] = replace()
print(items)
try:
    items[::2] = replace()
except ValueError:
    print("wrong size", items)


class Append:
    def __eq__(self, value):
        items.append(value)
        return False


items = [Append()]
print(items.count(4), items.index(5), items[1:])
