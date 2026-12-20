# SPDX-License-Identifier: MIT
from enum import Flag, CONFORM, Enum, member, nonmember, verify, UNIQUE, CONTINUOUS

@verify(UNIQUE, CONTINUOUS)
class Level(Enum):
    low = member(1)
    high = 2
    hint = nonmember('test')

class Mode(Flag, boundary=CONFORM):
    read = 1

print(Level.low.value, Level.hint, Mode(3) is Mode.read)
try:
    verify(CONTINUOUS)(Enum('Broken', {'a': 1, 'b': 3}))
except ValueError:
    print('gap')
