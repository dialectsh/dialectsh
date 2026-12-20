# SPDX-License-Identifier: MIT
import decimal as d, pickle
class MyContext(d.Context):
    pass
c = MyContext(prec=8, traps=[], flags=[d.Rounded])
e = pickle.loads(pickle.dumps(c))
print(e.prec, e.rounding, e.flags == c.flags, e.traps == c.traps)
