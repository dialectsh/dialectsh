# SPDX-License-Identifier: MIT
import operator as o
x = [4, 5, 6]
o.setitem(x, 1, 4)
print(o.itemgetter(2, 0)(x), o.countOf(x, 4), o.mul(3, 5))
print(o.methodcaller("upper")("abc"), o.attrgetter("real")(4))
it = iter([1, 2, 3])
next(it)
assert o.length_hint(it) == 2 and o.length_hint(iter(range(5))) == 5
