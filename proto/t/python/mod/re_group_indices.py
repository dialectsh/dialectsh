# SPDX-License-Identifier: MIT
import re
class Group:
    def __index__(self):
        return 2
m = re.match('(a)(bc)', 'abc')
print(m.group(Group()), m[Group()], m.span(Group()))
