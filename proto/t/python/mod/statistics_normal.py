# SPDX-License-Identifier: MIT
from statistics import NormalDist, StatisticsError

x = NormalDist.from_samples(iter([1, 2, 3]))
print(x, x.variance, x.zscore(4), x.cdf(2), round(x.pdf(2), 5))
print([round(v, 5) for v in x.quantiles()])
print(4 - x, -2 * x, x + NormalDist(1, 0))
print(round(x.overlap(NormalDist()), 6), len(x.samples(4, seed=3)))
try:
    NormalDist(1, 0).cdf(1)
except StatisticsError:
    print("zero spread")
