# SPDX-License-Identifier: MIT
import random
r = random.Random(90)
state = r.getstate()
value = r.getrandbits(63)
r.setstate(state)
print(value == r.getrandbits(63))
try:
    r.getrandbits(2, 1)
except TypeError:
    print('invalid')
