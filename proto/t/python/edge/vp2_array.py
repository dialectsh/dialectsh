# SPDX-License-Identifier: MIT
from array import array
from io import BytesIO

a = array("d", [1, float("nan")])
print(a == a, a != a, a <= a, a >= a, a.count(a[1]))
print(type(iter(a)).__name__)
b = array("i", [10])


class Probe:
    def __eq__(self, value):
        if value == 10:
            b.append(20)
        return value == 20


print(b.index(Probe()))


def source():
    yield 30
    print(b.tolist())
    yield 2**64


try:
    b.extend(source())
except OverflowError:
    print(b.tolist())
stream = BytesIO()
b.tofile(stream)
print(stream.getvalue() == b.tobytes())
b.clear()
print(len(b))

from array import _array_reconstructor
from pickle import dumps, loads

for sample in (array("Q", [2**64 - 1]), array("w", "🍐z"), array("d", [-0.5])):
    for protocol in (1, 3, 5):
        copy = loads(dumps(sample, protocol))
        print(copy.typecode, copy.tolist())
for fmt in (8, 9):
    print(_array_reconstructor(array, "l", fmt, b"\x00\x01\x00\x00"))


class Conversion:
    def __index__(self):
        print(len(b), b[0])
        b[0] += 1
        raise ValueError


b.append(10)
try:
    b.fromlist([1, Conversion()])
except ValueError:
    print(b.tolist())

print((array("h", [4]) + array("h", [5])).tolist())
