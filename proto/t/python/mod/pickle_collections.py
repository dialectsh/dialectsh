# SPDX-License-Identifier: MIT
import collections as c
import pickle
for proto in (0, 1, 2, 5):
    for obj in (c.UserDict(x=1), c.UserList([2]), c.UserString("abc"), c.defaultdict(list, x=[3])):
        other = pickle.loads(pickle.dumps(obj, proto))
        print(type(other) is type(obj), other == obj)
    print(other["missing"])
