# SPDX-License-Identifier: MIT
"""Immutable payloads have their own construction, slots and hash equality."""


class Flag(int):
    def __new__(cls, value):
        item = super().__new__(cls, value)
        item.label = "custom"
        return item

    def __bool__(self):
        return False

    def __rsub__(self, other):
        return 99

    def __add__(self, other):
        return super().__add__(other) + 1


flag = Flag(7)
d = {flag: "old"}
d[7] = "new"
print(bool(flag), flag + 2, flag.label)
print(len(d), d[flag], next(iter(d)) is flag, hash(flag) == hash(7))
print(type(flag + 2) is int, 5 - flag, 5 + flag, int(flag), float(flag))
print(bin(flag), flag % 5, flag << 1, flag == 7, 5 < flag, 7.0 == flag)


class Score(float):
    def __float__(self):
        return 9.0


s = Score(2.5)
print(s + 1, 1.25 * s, s / 5, s == 2.5, repr(s), float(s), int(s))


class Token(str):
    def __int__(self):
        return 42


t = Token("abc")
print(int(t), str(t), len(t), t[1:], "a" in t, "a" + t, t + "b")
print({"abc": 1}[t], {t: 2}["abc"], t.upper(), str.upper(t))
print(type(str(t)) is str, t == "abc", "abc" == t, t < "b", "b" > t)


class Plain:
    __getattr__ = len


print(Plain().name, type(Plain().name) is int)
print(repr([].append).startswith("<built-in method append of list object at 0x"))
