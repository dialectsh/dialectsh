# SPDX-License-Identifier: MIT
# Numerics, formatting, display, operator dispatch, sorting and builtins audit.

for fn, arg in (
    (int, "١٢٣".encode()),
    (float, "١.٥".encode()),
    (int, b"\xff"),
    (float, b"\xff"),
):
    try:
        fn(arg)
    except ValueError:
        print(fn.__name__, "ValueError")

class MyStr(str):
    pass

print(format(1 + 2j, MyStr(".2f")), format(1, MyStr("d")))
for bad_spec in (123, None):
    try:
        format(1, bad_spec)
    except TypeError:
        print("format_typeerr", type(bad_spec).__name__)

try:
    format("abc", ".999999999999999999999s")
except ValueError:
    print("huge_prec_valerr")

print(len(format(1.5, ".100f")), format(0.1, ".105f")[:24], format(1.5, ".105e")[:10])

class AlwaysLt:
    def __lt__(self, other):
        return True

print(len(sorted([AlwaysLt() for _ in range(10)])))
xs = [AlwaysLt() for _ in range(10)]
xs.sort()
print(len(xs))

mut_sort = [2, 1]
try:
    mut_sort.sort(key=lambda x: (mut_sort.append(0), mut_sort.pop(), x)[2])
except ValueError:
    print("sort_mutated_valerr")

nan_val = float("nan")
print(nan_val is nan_val, [nan_val] == [nan_val], [nan_val] != [nan_val], [nan_val] <= [nan_val], nan_val in [nan_val])
z_pos, z_neg = 0.0, -0.0
print(z_pos is z_neg, id(z_pos) == id(z_neg))
print(isinstance(hash(nan_val), int), len({nan_val: 1}), {nan_val: 1}[nan_val])

class MyInt(int):
    def __radd__(self, o): return "MyInt.__radd__"
    def __gt__(self, o): return "MyInt.__gt__"
    def __eq__(self, o): return "MyInt.__eq__"
    def __rdivmod__(self, o): return "MyInt.__rdivmod__"
    def __rpow__(self, o): return "MyInt.__rpow__"

class MyFloat(float):
    def __eq__(self, o): return "MyFloat.__eq__"

class PlainInt(int):
    pass

print(int.__eq__(1, 1.0), PlainInt(1) == MyFloat(1.0))

r1 = bool.__rand__(True, True)
r2 = bool.__and__(True, PlainInt(1))
print(r1, type(r1).__name__, r2, type(r2).__name__)

class ModStr(str):
    def __rmod__(self, o): return "ModStr.__rmod__"

class ModBytes(bytes):
    def __rmod__(self, o): return "ModBytes.__rmod__"

class M1(type):
    def __add__(cls, o): return "M1.__add__"
    def __lt__(cls, o): return "M1.__lt__"

class M2(M1):
    def __radd__(cls, o): return "M2.__radd__"
    def __gt__(cls, o): return "M2.__gt__"

class C1(metaclass=M1): pass
class C2(metaclass=M2): pass

print(1.0 + MyInt(2), 1.0 < MyInt(2), 1.0 == MyInt(1), divmod(5.0, MyInt(2)), 2.0 ** MyInt(3))
print("%s" % ModStr("x"), b"%s" % ModBytes(b"x"), C1 + C2, C1 < C2)

class Box:
    def __repr__(self):
        return f"Box({self.x!r})"

cyc = []
box = Box()
box.x = cyc
cyc.append(box)
print(repr(cyc))

class MyList(list):
    def __repr__(self):
        return f"MyList({super().__repr__()})"

ml = MyList()
ml.append(ml)
print(repr(ml))

class MutL:
    def __repr__(self):
        lst.clear()
        return "M"

lst = [MutL(), 1]
print(repr(lst))

class MutD:
    def __repr__(self):
        dct.clear()
        return "M"

dct = {1: MutD(), 2: 3}
print(repr(dct))

exec("class Trunc:\n    def __trunc__(self): return 42\nprint(int(Trunc()))", {"__name__": "m"})

class MyTuple(tuple):
    pass

class Proxy:
    @property
    def __class__(self):
        return int

print(isinstance(Proxy(), int), isinstance(1, MyTuple((int,))))
print([callable(t) for t in (type(None), type(...), type(NotImplemented))])

class FmtStr(str):
    def __str__(self):
        return self

    def __format__(self, spec):
        return f"FMT({spec})"

print(repr(format(1, " <05d")), repr(format(-1, " =05d")))
print(repr(format(0.0, "#.1")), repr(format(-0.0, "#.0")))
print(repr("{0!s:10}".format(FmtStr("hi"))))
try:
    "{0:{{<5}".format(1)
except ValueError:
    print("nested_brace_valerr")

class MySet(set):
    pass

class MyFrozenSet(frozenset):
    pass

print(repr(MySet([1])), repr(MySet()), repr(MyFrozenSet([1])), repr(MyFrozenSet()))
print(1, 2, sep=MyStr(","), end=MyStr("!\n"))
print(int("0" * 300000, 16))
