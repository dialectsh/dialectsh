# SPDX-License-Identifier: MIT
import random as r
for seed in (0, 42, -2**90-123):
    g = r.Random(seed)
    x = list(range(8))
    print(g.random(), g.randint(-2, 20), g.choice(x), g.randrange(9, 0, -2))
    g.shuffle(x)
    print(x, g.sample(x, 4), g.choices(x, k=3))
r.seed(13)
print(r.random(), r.getrandbits(65), round(r.gauss(), 8))
assert len(r.randbytes(0)) == 0
assert r.Random(42).randbytes(7) == bytes([157,121,177,163,49,128,28])
assert r.Random(7).sample("ab",4,counts=[2,4]) == r.Random(7).sample("aabbbb",4)
assert r.Random(7).uniform(1,3) == 1+2*r.Random(7).random()
assert r.Random(7).choices("ab", [0,1], k=4) == ["b"]*4
