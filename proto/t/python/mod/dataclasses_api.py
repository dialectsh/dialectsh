# SPDX-License-Identifier: MIT
from dataclasses import dataclass, field, asdict, astuple, fields, replace, FrozenInstanceError
@dataclass(order=True)
class A:
    x: int
    s: list = field(default_factory=list, compare=False)
    flag: bool = False
    def __post_init__(self):
        self.s.append(self.x)
a = A(1)
assert a < A(2) and a == A(1)
assert asdict(a) == dict(x=1,s=[1],flag=False)
assert fields(a)[1].name == "s" and astuple(a) == (1,[1],False)
@dataclass(frozen=True)
class B:
    x: int = 0
assert replace(B(),x=3) == B(3)
try:
    B().x = 2
except FrozenInstanceError:
    pass
else:
    assert False
print("ok")
