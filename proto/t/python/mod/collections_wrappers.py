# SPDX-License-Identifier: MIT
from collections import ChainMap, UserDict, UserList
a = UserDict(x=1)
b = ChainMap(a, {"x":2,"y":3})
assert b["x"] == 1 and b.parents["x"] == 2
b["z"] = 4
assert a.data["z"] == 4 and dict(b.new_child(y=8)) == dict(x=1,y=8,z=4)
l = UserList([2])
l.append(3)
assert l[:] == [2,3] and l.data[1] == 3
print("ok")
