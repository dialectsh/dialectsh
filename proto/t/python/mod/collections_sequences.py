# SPDX-License-Identifier: MIT
from collections import namedtuple, deque
Point = namedtuple("Point","x,y",defaults=[0])
p = Point(x=4)
assert p._fields == ("x","y") and p.y == 0
assert p._replace(y=3) == Point._make([4,3])
assert p._asdict() == {"x":4,"y":0} and repr(p) == "Point(x=4, y=0)"
d = deque(range(4),maxlen=3)
d.rotate(-1)
d.appendleft(8)
assert d.popleft() == 8 and list(d) == [2,3]
from copy import deepcopy
assert d <= d and d * 2 == deque([3,2,3])
d.append(d)
e = deepcopy(d)
assert e[-1] is e
print("ok")
