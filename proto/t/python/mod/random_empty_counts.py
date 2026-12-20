# SPDX-License-Identifier: MIT
import random

print(random.sample("ab", k=0, counts=[0, 0]))
try:
    random.choices([], weights=[])
except IndexError:
    print("empty")
