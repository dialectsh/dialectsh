# SPDX-License-Identifier: MIT
items = alias = [1]
items *= 2
print(items, alias, items is alias)
items *= False
print(items, alias, items is alias)


class Factor:
    def __index__(self):
        items.append(2)
        return 2


items *= Factor()
print(items, alias, items is alias)


class Replace:
    def __rmul__(self, other):
        return "replaced"


items *= Replace()
print(items, alias)
t = (1, 2, 3)
print(t * 1 is t, 1 * t is t, t[:] is t, tuple(t) is t)
