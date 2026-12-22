# SPDX-License-Identifier: MIT
from statistics import quantiles
print(quantiles(data=[1, 2, 3], n=2))
try:
    quantiles([1, 2, 3], 3)
except TypeError:
    print('keyword only')
