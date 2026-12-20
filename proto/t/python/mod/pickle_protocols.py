# SPDX-License-Identifier: MIT
import copyreg
import pickle
from io import BytesIO

class Record:
    def __init__(self, value):
        self.value = value

class State(Record):
    def __getstate__(self):
        return self.value + 1
    def __setstate__(self, value):
        self.value = value

class Reduced(Record):
    def __reduce__(self):
        return Record, (self.value + 2,)

class Version(Record):
    def __reduce_ex__(self, proto):
        return Record, (proto,)

class Registered(Record):
    pass

copyreg.pickle(Registered, lambda x: (Record, (x.value + 3,)))
values = [None, True, False, -42, 2**90, -2**80, 1.25, 3+2j, "hiλ\n", b"a\xff",
          bytearray(b"b"), (1, 2), {1: False}, {1, 2}, frozenset([3]), range(3), slice(4)]
cycle = []
cycle.append(cycle)
for p in range(6):
    f = BytesIO()
    pickle.dump(values, f, protocol=p)
    pickle.dump([cycle, cycle], f, p)
    f.seek(0)
    print(p, pickle.load(f) == values)
    a, b = pickle.load(f)
    print(a is b, a[0] is a)
    print([pickle.loads(pickle.dumps(c(7), p)).value
           for c in (Record, State, Reduced, Version, Registered)])
print(pickle.dumps({"x": [1, True, None, b"z"]}).hex())
for fn, x in [(pickle.loads, b"!"), (pickle.dumps, lambda: 1)]:
    try:
        fn(x)
    except pickle.PickleError as exc:
        print(type(exc).__name__)
