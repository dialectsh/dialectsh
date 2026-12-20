# SPDX-License-Identifier: MIT
class I(int): pass
class F(float): pass
class S(str): pass
class T(tuple): pass
print(f"{I(5):03d}", f"{F(1.5):.2f}", f"{I(1):>3}")
print(S("a") == "a", T((1,)) == (1,), {"a":1}[S("a")])
class M(type): pass
class C(metaclass=M): pass
class E:
    def __eq__(s, o): return True
a = C()
print(hash(a) == object.__hash__(a), str(a) == object.__repr__(a))
print(repr(C), str(C), E.__hash__)
class SS(str):
    def __hash__(s): return 42
class TT(int):
    def __eq__(s, o): return True
print(hash(SS("a")))
try: hash(TT(1))
except TypeError as e: print(e)
class L(str):
    def __str__(s): return "WRONG"
class O:
    def __repr__(s): return L("r")
    def __str__(s): return L("s")
o=O()
print(type(repr(o)).__name__, repr([o]), "%s|%r" % (o, o), f"<{o}>")
C.__qualname__ = L("Q")
print(repr(C))
try: del C.__qualname__
except TypeError: print("TypeError")
class D(dict):
    def __eq__(self, other): return True
class S(set):
    def __eq__(self, other): return True
print(D(a=1) != {"a": 2}, {"a": 2} != D(a=1), S({1}) != {2}, {2} != S({1}))
print(hasattr(dict, "__ne__"), hasattr(frozenset, "__ne__"))
items = {1, 2}
it = iter(items)
items.add(3)
for i in range(3):
    try:
        next(it)
        print("advanced")
    except (RuntimeError, StopIteration) as error:
        print(type(error).__name__)
    if i == 0:
        items.remove(3)

def arg():
    print("arg")
    return "a"

class Trace:
    def __str__(self):
        print("convert")
        return "value"

fmt = "%4.2s|%s"
print("%4.2s|%s" % (Trace(), arg()))
print(fmt % (Trace(), arg()))

class Boom:
    def __str__(self):
        raise ValueError("str")

try:
    "%s %s" % (Boom(), 1 / 0)
except Exception as exc:
    print(type(exc).__name__)

class Formatted(str):
    def __str__(self):
        return self

    def __format__(self, spec):
        return "custom"

print("%s" % (Formatted("ok"),))

a = []
print("%s %s" % (a, a.append(1)))

class Text:
    def __str__(self):
        return Formatted("ok")

print("%s" % (Text(),))
