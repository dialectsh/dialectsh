# SPDX-License-Identifier: MIT
from statistics import median_grouped, harmonic_mean, geometric_mean
print(median_grouped([1, 2, 2, 2, 2, 3, 4]))
print(round(geometric_mean([1, 4, 16]), 5))
print(harmonic_mean([2, 3], [1, 2]), harmonic_mean([0, 3], [0, 1]))
