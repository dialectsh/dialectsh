# SPDX-License-Identifier: MIT
from functools import partial, partialmethod

def args(*values, **kw):
    return values, kw

class C:
    one = partialmethod(args, 1, k=1)
    two = partialmethod(one, 2, k=3)
    more = partialmethod(partial(args, flag=True), 4)

obj = C()
for method in (obj.two, obj.more):
    values, fields = method(7)
    print(method.__self__ is obj, values[0] is obj, values[1:], fields)
print("k=3" in repr(C.__dict__["two"]))
