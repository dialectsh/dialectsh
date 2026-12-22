# SPDX-License-Identifier: MIT
import unittest.util as util

print(util._count_diff_all_purpose([[1], [1]], [[2]]))
print(util._count_diff_hashable("aba", "cb"))
a, b = [1, 2, 1, 3], [2, 4]
print(util.unorderable_list_difference(a, b), a, b)
