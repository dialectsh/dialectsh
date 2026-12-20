# SPDX-License-Identifier: MIT
import pprint as p
x = []
x.append(x)
print(p.isrecursive(x), p.PrettyPrinter().isreadable(x), p.isrecursive([[], []]))
print(p.pformat(list(range(6)), width=9, compact=True))
