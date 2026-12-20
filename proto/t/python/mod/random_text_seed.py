# SPDX-License-Identifier: MIT
from random import Random

r = Random()
for value in ["été", b"seed", bytearray(b"seed")]:
    r.seed(value)
    print(r.getrandbits(52), value)
for value in ["été", b"seed"]:
    r.seed(value, version=1)
    print(r.getrandbits(52))
