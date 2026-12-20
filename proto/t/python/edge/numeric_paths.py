# SPDX-License-Identifier: MIT
print(sum([1e16, 1.0, -1e16]), sum([0.1] * 10), sum([1e16, 1, -1e16]))
print(sum([-1e16, 0.1, 0.2, 1e16]), sum([float("inf"), 1.0]))
print(sum([], -0.0), sum([1e308, 1e308]), sum([1e16, 1.0, -1e16], start=0.0))
print(sum([1e16, True, -1e16]), sum([2 ** 80, 1e100, 1.0, -1e100]))
class Offset(int):
    def __radd__(self, value):
        print("radd", value)
        return 2.0

class Reader:
    def __radd__(self, value):
        print("partial", value)
        return value * 7

print(sum([Offset(3), 4.0]), sum([1.0, Offset(3)]))
print(sum([1e16, 1.0, -1e16, Reader()]))
class Watch:
    def __iter__(self):
        print("iter")
        return iter([])

class Text(str):
    pass
for seed in ["", b"", bytearray(), Text("bad")]:
    try:
        sum(Watch(), start=seed)
    except TypeError as exc:
        print(type(exc).__name__)

for a, b in [(2**63 - 1, 1), (-2**63, -1), (-200, 17), (8, -3), (0, 3)]:
    print(a + b, a - b, a * b, a // b, a % b, a < b, a >= b)
    a += b
    print(a)
for a, b in [(1.0, 2), (9, -2.0), (-0.0, 7.0), (-0.0, -3)]:
    print(a + b, a - b, a * b, a // b, a % b, a < b, a >= b)
    a %= b
    print(a)
