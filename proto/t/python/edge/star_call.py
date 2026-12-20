# SPDX-License-Identifier: MIT
def f(*args, **kw):
    print(args)

a = [1]
f(*a, k=a.append(2))
f(0, *a, k=a.append(3))
