# SPDX-License-Identifier: MIT
from __future__ import annotations
import inspect,typing
T = int
class A[T]:
    x: T
    def f(self,x:T)->T: ...
def f[T](x:T)->T: ...
for obj in (A,A.f,f):
    print(obj.__type_params__)
    for fn in (typing.get_type_hints,lambda o:inspect.get_annotations(o,eval_str=True)):
        print(fn(obj))
    print(typing.get_type_hints(obj,localns={"T":str}))

f.__wrapped__ = f
try:
    typing.get_type_hints(f)
except ValueError:
    print("cycle")
