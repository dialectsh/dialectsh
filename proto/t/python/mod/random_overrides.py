# SPDX-License-Identifier: MIT
import random
random.Random.random = lambda self: 0.25
print(random.uniform(2, 6), random.Random().uniform(0, 4))
random.Random.gammavariate = lambda self, a, b: a
print(random.betavariate(1, 3))
