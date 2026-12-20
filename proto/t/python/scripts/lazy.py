# SPDX-License-Identifier: MIT
values = (n*n for n in range(10))
print(any(n > 5 for n in values), next(values), sum(values))
