# SPDX-License-Identifier: MIT
"""Conversions, reflected division, reentrant comparisons and shared values."""


class Value:
    def __index__(self):
        return 65

    def __divmod__(self, other):
        return NotImplemented

    def __rdivmod__(self, other):
        return "reverse", other


v = Value()
print(chr(v), hex(v), oct(v), bin(v))
for x in (0, 0xD800, 0x10FFFF):
    print(ord(chr(x)))
for x in (-1, 0x110000):
    try:
        chr(x)
    except ValueError:
        print("range")
for x in ("", "ab", 1):
    try:
        ord(x)
    except TypeError:
        print("ord")
print(divmod(17, v), divmod(-7, 3), divmod(7.5, -3), divmod(True, True))
print(bin(-15), oct(0), hex(-255))
try:
    divmod(42, 0)
except ZeroDivisionError:
    print("zero")


class Clear:
    def __eq__(self, other):
        items.clear()
        return True


items = [Clear(), 2]
print(items.remove(4), items)
items = [[], 1, True]
copy = items.copy()
items[0].append("same")
print(items.remove(True), items, copy)
try:
    items.remove("absent")
except ValueError:
    print("missing")
d = dict.fromkeys((i % 3 for i in range(5)), [])
d[0].append("shared")
print(d, d.fromkeys("ab", False), dict.fromkeys("aba"))
print(d.__setitem__(1, None), d.__delitem__(2), d)

print("Mixed".upper(), "Mixed".lower(), int(v))
print(int(" -0x_8000_0000_0000_0000 ", 0), int("+7fffffffffffffff", 16))
print(int("00_0", 0), int("0123"), int("1_2_3"), int("Z", 36), int("0b10", 16))
for text, base in (("0123", 0), ("0x__1", 16), ("", 10), ("10", 1), ("1_", 2)):
    try:
        int(text, base)
    except ValueError:
        print("invalid")
