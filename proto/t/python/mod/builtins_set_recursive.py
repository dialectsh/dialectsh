# SPDX-License-Identifier: MIT
class Member:
    def __repr__(self):
        return repr(self.group)

class Group(set):
    pass

for kind in (set, frozenset, Group):
    item = Member()
    item.group = kind([item])
    print(item.group)
