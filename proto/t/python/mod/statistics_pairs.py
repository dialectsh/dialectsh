# SPDX-License-Identifier: MIT
from statistics import correlation, covariance, linear_regression, fmean

x = [1, 2, 3]
y = [5, 6, 6]
print(covariance(x, y), round(correlation(x, y, method="ranked"), 6))
print(linear_regression(x, [4, 6, 8]))
print(linear_regression(x, [2, 4, 6], proportional=[1]).slope)
print(fmean(iter(y), weights=[1, 1, 2]))
