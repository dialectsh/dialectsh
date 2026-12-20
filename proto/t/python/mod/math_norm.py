# SPDX-License-Identifier: MIT
import math
print(math.copysign(1, math.nan))
for x, y in [(0.125, 12.35), (1.29, 2.312), (13.7, 91.25)]:
    print(math.hypot(x, y).hex(), math.hypot(y, x).hex())
