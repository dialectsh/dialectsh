# SPDX-License-Identifier: MIT
import bisect as b
a = [1,2,2,4]
print(b.bisect_left(a,2), b.bisect(a,2))
b.insort(a,3)
print(a, b.bisect(a,3,key=abs))
