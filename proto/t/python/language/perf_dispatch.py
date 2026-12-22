# SPDX-License-Identifier: MIT
"""Live namespace changes, method shadows, long calls and suspended handlers."""
import sys

x = False
print(x)
globals()[(42,)] = "hashed"
x = 0
print(x, globals().pop((42,)))
del x
try:
    print(x)
except NameError:
    print("deleted")


class Mapping(dict):
    def __setitem__(self, key, value):
        print("store", key, value)
        super().__setitem__(key, value)


exec("x = False\ny = x\nx = 3", {}, Mapping())


class Receiver:
    def data(self, a, b, c, d, e):
        return self.value, a, b, c, d, e


obj = Receiver()
obj.value = 4
for i in range(3):
    print(obj.data(1, 2, 3, False, None))
    if i == 0:
        obj.__dict__["data"] = lambda *args: args
    elif i == 1:
        del obj.data


def state():
    for _ in range(3):
        yield type(sys.exc_info()[1]).__name__


it = state()
print(next(it))
try:
    1 / 0
except ZeroDivisionError:
    print(next(it))
print(next(it))

items = [1, 2]
items[-2] = 4
for index in (-2**63, 2**63 - 1):
    try:
        items[index] = 5
    except IndexError:
        print("bounds", items)
