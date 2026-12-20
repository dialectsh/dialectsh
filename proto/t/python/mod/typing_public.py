# SPDX-License-Identifier: MIT
import typing as t
print(len(t.__all__), all(hasattr(t, n) for n in t.__all__))
print(t.DefaultDict(int)["x"], t.NewType("Id", int)(3))
print(t.TypeAliasType("Num", int).__value__, t.assert_type(4, int))
try:
    t.assert_never(False)
except AssertionError as e:
    print(e)
@t.overload
def identity(x: int) -> int: ...
def identity(x):
    return x
print(len(t.get_overloads(identity)))
t.clear_overloads()
print(t.get_overloads(identity))
class Item(t.TypedDict):
    value: int
print(t.is_typeddict(Item))
