# SPDX-License-Identifier: MIT
from contextvars import ContextVar, copy_context, Token
v = ContextVar('v', default=False)
t = v.set(3)
c = copy_context()
v.reset(t)
print(t.old_value is Token.MISSING, v.get(), c[v], c.run(v.get))
try:
    v.reset(t)
except RuntimeError:
    print('used')
