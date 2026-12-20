# SPDX-License-Identifier: MIT
import heapq as h
a = [5, 1, 3, 2]
h.heapify(a)
h.heappush(a, 0)
print(h.heappop(a), h.heapreplace(a, 6), h.heappushpop(a, 7), a)
print(h.nlargest(2, a), h.nsmallest(2, a), list(h.merge([1,4], [2,3])))
