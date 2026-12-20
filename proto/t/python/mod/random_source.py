# SPDX-License-Identifier: MIT
import random
r = random.SystemRandom()
random._urandom = lambda n: b"x" * n
print(r.randbytes(5))
