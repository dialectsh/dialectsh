# SPDX-License-Identifier: MIT
# UserList, UserDict and ChainMap: operators and methods, and those a subclass changes by one of the item methods.
import copy, json, pickle
from collections import ChainMap as C, UserDict as D, UserList as L, UserString as S, deque
from collections.abc import MutableMapping, MutableSequence, Sequence


def t(expression):
    try:
        value = eval(expression)
        print(expression, type(value).__name__, value)
    except Exception as error:
        print(expression, type(error).__name__)


def m(obj, name, *args, **kw):
    try:
        value = getattr(obj, name)(*args, **kw)
        print(name, args, list(kw), type(value).__name__, value, obj)
    except Exception as error:
        print(name, args, list(kw), type(error).__name__, obj)


class DS(D):
    def __setitem__(self, k, v):
        print("set", k, end=" ")
        super().__setitem__(str(k), v)


class DM(D):
    def __missing__(self, k):
        return k * 2


class DG(D):
    def __getitem__(self, k):
        return ("got", self.data[k])


class LG(L):
    def __getitem__(self, k):
        return ("got", self.data[k])


l = L([3, 1, 2])
d = D(a=1, b=2)
for expression in """
l + [4]
l + (4, 5)
l + L([6])
l + "ab"
[4] + l
(4,) + l
l + 3
l * 2
2 * l
l * "a"
l == [3, 1, 2]
l == L([3, 1, 2])
l < [4]
l > L([1])
l < 3
[4] > l
l != (3, 1, 2)
l == (3, 1, 2)
2 in l
9 in l
l[0]
l[0:2]
l[-9]
l["a"]
list(reversed(l))
sorted(l)
max(l)
sum(l)
l.index(1)
l.index(1, 2)
l.count(1)
L()
L(None)
L("abc")
L(x for x in (1, 2))
L(initlist=[1])
L(1)
L([1], 2)
hash(l)
repr(l)
copy.copy(l)
copy.deepcopy(l)
pickle.loads(pickle.dumps(l))
list(LG([1, 2]))
L[int]
bool(L())
[*l]
d | {"c": 3}
{"c": 3} | d
d | d
d | D(z=1)
d | [("a", 1)]
d == {"a": 1, "b": 2}
d == D(a=1, b=2)
d == [1]
d != {}
"a" in d
d["a"]
d["z"]
d.get("a")
d.get("z")
d.get("z", 5)
d.get(key="z", default=5)
DM().get("x")
DM()["x"]
"x" in DM()
DM().pop("x")
DM().setdefault("x", 1)
D([("a", 1)])
D({"a": 1}, b=2)
D(None)
D(None, a=1)
D(dict=1)
D(self=1)
D(1)
D({}, {})
D.fromkeys("ab")
D.fromkeys("ab", 1)
DM.fromkeys([1])
d.keys()
d.values()
d.items()
d.keys() & {"a"}
sorted(d.keys() | {"q"})
d.keys() - {"a"}
d.items() & {("a", 1)}
d.keys() == {"a", "b"}
("a", 1) in d.items()
1 in d.values()
len(d.keys())
sorted(d.items())
reversed(d)
hash(d)
{**d}
dict(d)
DS(a=1)
DS({1: 2})
DS([(1, 2)], z=3)
DS({1: 1}).copy()
DS({1: 1}) | {2: 2}
DS.fromkeys([1])
DG(a=1).pop("a")
DG(a=1).get("a")
list(DG(a=1).items())
DG(a=1) == {"a": 1}
copy.copy(DS({1: 1}))
copy.deepcopy(d)
pickle.loads(pickle.dumps(d))
json.dumps(d)
D[int, str]
bool(D())
{} == D()
{"a": 1} == D(a=1)
isinstance(d, MutableMapping)
isinstance(l, MutableSequence)
isinstance(S("a"), Sequence)
isinstance(S("a"), str)
isinstance(deque(), MutableSequence)
isinstance(C(), MutableMapping)
[c.__name__ for c in C.__mro__]
C({1: 1}).setdefault(2, 3)
C({1: 1}, {2: 2}) == {1: 1, 2: 2}
C({1: 1}).popitem()
C().popitem()
C().pop("a")
C({1: 1}).pop(1)
vars(d)
vars(S("a"))
C({1: 1}).items()
C({1: 1}).keys()
C({1:1}).copy()
C({}, {1: 1}).values()
bool(C())
copy.copy(C({1: 1}))
vars(C({1: 1}))
""".strip().split("\n"):
    t(expression)
for a in (
    ("append", 1), ("append",), ("insert", 0, 9), ("extend", (7, 8)), ("extend", L([6])), ("extend", 3),
    ("pop",), ("pop", 0), ("pop", 99), ("remove", 9), ("remove", 99), ("reverse",), ("sort",),
    ("__iadd__", (1, 2)), ("__iadd__", L([1])), ("__imul__", 2), ("__delitem__", 0),
    ("__delitem__", slice(0, 2)), ("__setitem__", 0, 5), ("__setitem__", slice(0, 1), [7, 7]), ("copy",),
    ("clear",), ("pop",), ("clear", 1),
):
    m(l, *a)
m(l, "append", item=2)
m(l, "insert", i=0, item=2)
m(l, "pop", i=0)
l.extend([1, 2, 3])
m(l, "sort", key=lambda x: -x)
m(l, "sort", reverse=True)
for a in (
    ("pop", "a"), ("pop", "a"), ("pop", "a", None), ("pop",), ("setdefault", "q"), ("setdefault", "w", 1),
    ("update", {"a": 1}), ("update", [("r", 1)]), ("update", 1), ("update",), ("__ior__", {"k": 1}),
    ("__ior__", D(j=1)), ("__ior__", [("v", 1)]), ("popitem",), ("copy",), ("clear",), ("popitem",),
    ("clear", 1), ("__delitem__", "zz"),
):
    m(d, *a)
m(d, "update", {"x": 1}, y=2)
m(d, "update", self=3, other=4)
o = l
l += [1]
print(o is l)
l *= 2
print(o is l, l)
x = DS({1: 1})
x.tag = "t"
y = x.copy()
print(y.tag, y, type(y).__name__, y.data is x.data)
x = L([1])
x.tag = 2
y = copy.copy(x)
y.append(3)
print(x, y, y.tag)
print(vars(x.copy()))
