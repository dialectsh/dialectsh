# SPDX-License-Identifier: MIT
import heapq
h = [3, 5, 1, 7]
heapq._heapify_max(h)
print(heapq._heappop_max(h), heapq._heapreplace_max(h, 6), h)
class Mutate:
    def __lt__(self, other):
        h.clear()
        return False
try:
    heapq.heappush(h, Mutate())
except (RuntimeError, IndexError):
    print("changed")
