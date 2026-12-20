# SPDX-License-Identifier: MIT
import _bisect
a = ["a", "bb"]
_bisect.insort_right(a, "c", key=len)
print(a, _bisect.bisect_left(a, 2, key=len))
