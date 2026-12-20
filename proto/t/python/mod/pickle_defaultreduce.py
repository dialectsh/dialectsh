# SPDX-License-Identifier: MIT
import pickle, copyreg, datetime
class A:
    def __init__(self): self.v = 1
class B:
    def __reduce__(self): return (B, ())
class C:
    __reduce__ = object.__reduce__
a = A()
r = a.__reduce_ex__(2)
print(r[0] is copyreg.__newobj__, r[1][0] is A, r[2])
r = a.__reduce_ex__(1)
print(r[0] is copyreg._reconstructor, r[1], r[2])
print(B().__reduce_ex__(4))
for p in range(6):
    print(p, pickle.loads(pickle.dumps(a, p)).v, type(pickle.loads(pickle.dumps(B(), p))).__name__, type(pickle.loads(pickle.dumps(C(), p))).__name__)
print(datetime.tzinfo.__reduce__ is not None, hasattr(object, "__reduce_ex__"))
