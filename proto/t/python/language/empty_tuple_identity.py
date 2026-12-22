# SPDX-License-Identifier: MIT
empty = ()
print(empty is tuple(), empty is tuple([]), empty is (1,)[:0])
class Child(tuple):
    pass
print(type(Child()), Child() is empty)
