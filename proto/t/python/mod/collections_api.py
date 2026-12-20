# SPDX-License-Identifier: MIT
from collections import Counter, OrderedDict, defaultdict
a = Counter("baac")
assert a.most_common(2) == [('a',2),('b',1)]
assert a['z'] == 0 and (a - Counter("aa")) == {'b':1,'c':1}
assert (a + a).total() == 8 and list(a.elements()) == list("baac")
d = defaultdict(list)
d["x"].append(1)
assert d == {"x":[1]}
o = OrderedDict(a=1,b=2)
o.move_to_end("b",last=False)
assert o.popitem(last=False) == ("b",2)
assert Counter(a=1) == Counter(a=1,b=0) < Counter(a=2)
ref = a
a &= Counter("aa")
assert ref is a and a == Counter(a=2)
assert d.copy().default_factory is list and isinstance(a.copy(),Counter)
print("ok")
