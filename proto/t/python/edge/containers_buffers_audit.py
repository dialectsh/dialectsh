# SPDX-License-Identifier: MIT
# Containers, dict views, sets, iteration, bytes, codecs and memoryview audit.

a = []
a.append(a)
b = []
b.append(b)
for fn in (lambda: a == b, lambda: a < b):
    try:
        fn()
    except RecursionError:
        print("list_cyc_recerr")

d1 = {}
d1[1] = d1
d2 = {}
d2[1] = d2
try:
    d1 == d2
except RecursionError:
    print("dict_cyc_recerr")

class SubList(list):
    pass

sl = SubList([1, 2])
sl.extend(sl)
print(sl)

class CustomMul:
    def __rmul__(self, other):
        return "custom_rmul"

print([1] * CustomMul(), SubList([1]) * CustomMul())

s = {1, 2}
try:
    del s[1]
except TypeError:
    print("del_set_typeerr")

class Evil:
    def __eq__(self, other):
        rhs.clear()
        return True

class Catch:
    def __eq__(self, other):
        return False

lhs = [Evil(), Catch()]
rhs = [Evil(), 2]
print(lhs == rhs)
lhs = [Evil(), 1]
rhs = [Evil(), 2]
print(lhs < rhs)

class ZeroEq:
    def __eq__(self, other):
        return 0

it = iter([ZeroEq(), ZeroEq()])
print(len(list(iter(lambda: next(it), object()))))

class NeverEq:
    def __eq__(self, other):
        return False

sentinel, calls = NeverEq(), 0
def step():
    global calls
    calls += 1
    if calls > 3:
        raise StopIteration
    return sentinel

print(len(list(iter(step, sentinel))))

mv = memoryview(b"abcd")[0:1:-1]
print(mv.shape, mv.strides, mv.c_contiguous, mv.f_contiguous, mv.contiguous)
try:
    _ = mv in b"abcd"
except BufferError:
    print("mv_noncontig_buferr")
try:
    mv.cast("b")
except TypeError:
    print("mv_cast_typeerr")

print(memoryview(b"\x00\x3c").cast("e")[0])
ba = bytearray(2)
f16 = memoryview(ba).cast("e")
for val in (0.0, -0.0, 1.0, -1.5, 65504.0, float("inf"), float("-inf"), float("nan"), 1e-8, 65520.0):
    try:
        f16[0] = val
        print(repr(f16[0]), ba.hex())
    except ValueError:
        print("f16_valerr")

class ViewRhs:
    def __iter__(self):
        return iter([3])

    def __ror__(self, other):
        return "hijacked"

print({1: 2}.keys() | ViewRhs())

class ViewSet(set):
    def __eq__(self, other):
        return "hijacked"

print({1: 2}.keys() == ViewSet({1}))
print({1: 2}.keys().__len__(), list({1: 2, 3: 4}.values().__reversed__()))

class MyTuple(tuple):
    pass

print(MyTuple((1, 2)) in {1: 2}.items())

class MyStr(str):
    pass

ud = {}
ud.update(**{MyStr("a"): 1})
print(type(next(iter(ud))).__name__)

try:
    {frozenset({1})}.isdisjoint([{1}])
except TypeError:
    print("isdisjoint_typeerr")

armed = False
class ClearKey:
    def __init__(self, v):
        self.v = v

    def __hash__(self):
        return 1

    def __eq__(self, other):
        global armed
        if armed:
            armed = False
            src_set.clear()
        return self.v == other.v

dst_set = {ClearKey(1)}
src_set = {ClearKey(2), ClearKey(3)}
armed = True
dst_set.update(src_set)
print(len(dst_set), len(src_set))

class MyBytes(bytes):
    pass

print(b"a" + memoryview(b"b"), MyBytes(b"a") + memoryview(b"b"))

try:
    _ = b"%d" % memoryview(b"42")
except TypeError:
    print("bytefmt_mv_typeerr")

try:
    _ = b"%10000000000000000000000d" % 1
except ValueError:
    print("bytefmt_width_valerr")

try:
    b"a".ljust(3, memoryview(b"*"))
except TypeError:
    print("ljust_mv_typeerr")

print(b"a".decode(" utf-8 "))
try:
    b"\xff".decode("utf-8", "xmlcharrefreplace")
except TypeError:
    print("xmlcharref_decode_typeerr")
print("\u00e9".encode("ascii", "namereplace"))
