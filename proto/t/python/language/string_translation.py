# SPDX-License-Identifier: MIT
"""String translation uses ordinals and arbitrary Python mapping lookups."""


class Text(str):
    pass


class Number(int):
    pass


class Table:
    def __init__(self, entries):
        self.entries = entries
        self.lookups = []

    def __getitem__(self, code):
        self.lookups.append(code)
        if code in self.entries:
            return self.entries[code]
        raise LookupError(code)


for table in [
    str.maketrans("😀éas", "aß😀b"),
    "".maketrans("aa😀", "xyé", "😀s"),
    Text.maketrans({"ß": "ss", 97: "A", Text("é"): Number(65), "😀": None}),
    str.maketrans({"a": 42, 97: False, 0: 0x10ffff, -1: "unused"}),
    {97: "", 98: chr(0xd800), 99: 0x10ffff},
]:
    print(table, repr("abc😀éßs\0".translate(table)))
    for value in ["ababa", "aéa😀a"]:
        watched = Table(table)
        print(repr(str.translate(value, watched)), watched.lookups)

print(repr("".translate(None)))
print(repr("\x00\x01\x02A".translate(["a", None, 98])))
print(repr("\x00\x01\x02".translate("😀X")))
print(repr("\x00\x01\x02".translate(b"abc")))
print(repr(chr(0xdcff).translate(str.maketrans({chr(0xdcff): "surrogate"}))))


class Broken:
    def __getitem__(self, code):
        raise RuntimeError(code)


class Mapping(dict):
    pass


for function, args in [
    (str.maketrans, (Mapping(),)), (str.maketrans, ({"": 1},)),
    (str.maketrans, ({"ab": 1},)), (str.maketrans, ({None: ""},)),
    (str.maketrans, ("é", "ab")), (str.maketrans, ("a", "b", None)),
    ("a".translate, ({97: -1},)), ("a".translate, ({97: 0x110000},)),
    ("a".translate, ({97: 10**80},)), ("a".translate, ({97: b"a"},)),
    ("a".translate, (Broken(),)), ("a".translate, (None,)),
]:
    try:
        print(function(*args))
    except Exception as exc:
        print(type(exc).__name__)
