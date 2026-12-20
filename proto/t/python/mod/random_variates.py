# SPDX-License-Identifier: MIT
from random import Random

r = Random(23)
for f, args in [(r.triangular, (1, 5, 2)), (r.expovariate, ()),
                (r.normalvariate, ()), (r.lognormvariate, (0, 1)),
                (r.paretovariate, (2,)), (r.weibullvariate, (3, 4)),
                (r.gammavariate, (1, 2))]:
    print(round(f(*args), 8))
print(0 <= r.vonmisesvariate(1, 3) < 6.29, 0 <= r.betavariate(2, 4) <= 1)
print(r.binomialvariate(n=10, p=1), 0 <= r.binomialvariate(1000, 0.3) <= 1000)
for f, args in [(r.gammavariate, (0, 1)), (r.binomialvariate, (10, 2))]:
    state = r.getstate()
    try:
        f(*args)
    except ValueError:
        print(state == r.getstate())
