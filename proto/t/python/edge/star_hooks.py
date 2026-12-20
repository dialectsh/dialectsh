# SPDX-License-Identifier: MIT
class I:
    def __iter__(self):
        print("iter")
        return self
    def __next__(self): raise StopIteration
    def __length_hint__(self):
        print("hint")
        return 0

*a, = I()
print(a)

class Bad(I):
    def __length_hint__(self): raise ValueError

try: *a, = Bad()
except ValueError: print("tail")
try: a, *b = [1, *Bad()]
except ValueError: print("spread")
