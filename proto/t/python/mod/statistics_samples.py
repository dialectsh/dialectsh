# SPDX-License-Identifier: MIT
from statistics import mean, median, mode, stdev, variance, quantiles
for d in ([1,2,2,3], [1.5, 3.5, 4.0]):
    print(mean(d), median(d), mode(d), stdev(d), variance(d))
    print(quantiles(d), quantiles(d,n=3,method='inclusive'))
print(quantiles([4]), mean([1e20, 1, -1e20]))
