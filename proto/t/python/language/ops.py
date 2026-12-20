# SPDX-License-Identifier: MIT
print(7 + 4, 7 - 4, 7 * 4, 7 / 4, -7 // 4, -7 % 4, 3 ** 4)
print(-7.0 // 4, -7 % 4.0, 3 + 0.5)
print(1 << 8, -9 >> 2, 5 & 3, 5 | 3, 5 ^ 3, ~5, +True, not [])
print('a' + 'b', 3 * 'ab', [1] * 2, (1,) + (2,), [1] + [2])
values = [1]
alias = values
values += values
values += (2, 3)
print(alias, alias is values, alias is not [])
print([1, 2] < [1, 3], (1, 2) >= (1,), 'é' > 'z')
print(1 == True, 2 != True, 2 in alias, 4 not in alias)


class Left:
    def __add__(self, other):
        return NotImplemented

    def __lt__(self, other):
        return NotImplemented


class Right:
    def __radd__(self, other):
        return 42

    def __gt__(self, other):
        return True

    def __neg__(self):
        return -42


print(Left() + Right(), Left() < Right(), -Right())
try:
    1 << -1
except ValueError:
    print('negative shift')
try:
    1 / 0
except ZeroDivisionError:
    print('division by zero')


class Base:
    def __add__(self, other):
        return "base add"

    def __radd__(self, other):
        return "base reflected"


class Inherited(Base):
    pass


class Reflected(Base):
    def __radd__(self, other):
        return "subclass reflected"


print(Base() + Inherited(), Base() + Reflected())
