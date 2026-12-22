# SPDX-License-Identifier: MIT
from decimal import Context, Inexact
c = Context(flags=[Inexact])
try:
    c.flags = []
except TypeError:
    print(c.flags[Inexact])
c.flags = dict(c.traps)
print(c.flags[Inexact])
