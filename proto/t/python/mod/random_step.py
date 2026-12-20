# SPDX-License-Identifier: MIT
import random
r = random.Random(12)
state = r.getstate()
for args in ((6, None, 2), (6, None, False), (1, 3, False)):
    try:
        r.randrange(*args)
    except (ValueError, TypeError) as e:
        print(type(e).__name__)
print(state == r.getstate())
