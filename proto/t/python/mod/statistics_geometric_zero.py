# SPDX-License-Identifier: MIT
from statistics import geometric_mean
from math import inf, nan
for x in (4, nan, inf):
    print(geometric_mean([x, -0.0]))
