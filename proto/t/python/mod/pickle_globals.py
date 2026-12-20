# SPDX-License-Identifier: MIT
import pickle

class Outer:
    class Inner:
        __slots__ = ("value",)

for p in range(6):
    values = (len, int, type(None), Ellipsis, NotImplemented, Outer.Inner)
    print(p, all(pickle.loads(pickle.dumps(x, p)) is x for x in values))
    if p >= 2:
        obj = Outer.Inner()
        obj.value = obj
        copy = pickle.loads(pickle.dumps(obj, p))
        print(copy.value is copy)
print(pickle.dumps(-2**63).hex())

class Keyword:
    def __new__(cls, *, number):
        x = object.__new__(cls)
        x.number = number
        return x
    def __getnewargs_ex__(self):
        return (), {"number": self.number}
    def __getstate__(self):
        return None

for p in range(2, 6):
    print(pickle.loads(pickle.dumps(Keyword(number=p), p)).number)
print(pickle.loads(pickle.dumps(False, protocol=False)))
