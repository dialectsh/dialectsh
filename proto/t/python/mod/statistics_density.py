# SPDX-License-Identifier: MIT
from statistics import kde, kde_random
sample = [0, 1, 2]
for name in ['normal', 'triangular', 'quartic', 'cosine', 'sigmoid', 'uniform']:
    f = kde(sample, 2, name)
    c = kde(sample, 2, name, cumulative=True)
    print(f.__name__, c.__name__, round(f(1), 7), round(c(1), 7))
sample.append(100)
print(f(100))
r = kde_random([1, 2], 1, 'uniform', seed=42)
print([round(r(), 5) for i in range(3)])
