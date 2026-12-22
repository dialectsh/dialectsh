# SPDX-License-Identifier: MIT
from enum import Enum, Flag, auto

class Ordered(Enum):
    _order_ = 'first, second alias'
    first = 1
    second = 2
    alias = 2

print([item.name for item in Ordered])
for order in ('second first', 'first second third', ['first']):
    try:
        class Invalid(Enum):
            _order_ = order
            first = 1
            second = 2
    except TypeError:
        print('bad order')

try:
    class Extended(Ordered):
        third = 3
except TypeError:
    print('cannot extend')

try:
    Ordered('Other', 'a b')
except ValueError:
    print('not a factory')

for initial in ('red', 2.5):
    try:
        class Automatic(Enum):
            first = initial
            second = auto()
        print(Automatic.second.value)
    except TypeError:
        print('not incrementable')

class Bits(Flag):
    _order_ = ['a', 'b', 'both']
    a = 1
    b = 2
    both = 3
print([item.name for item in Bits])

calls = []
class Parent(Enum):
    value = 1
    def __init_subclass__(cls):
        calls.append(cls.__name__)

try:
    class Child(Parent):
        other = 2
except TypeError:
    print('rejected before hooks', calls)
