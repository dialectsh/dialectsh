# SPDX-License-Identifier: MIT
class Flag:
    def __init__(self, value):
        self.value = value

    def __bool__(self):
        print("checked", self.value)
        return self.value

    def __lt__(self, other):
        return self


on, off = Flag(True), Flag(False)
print((off and 1 and 2) is off)
print((on or 1 or 2) is on)
if off and on:
    print("wrong")
if (off and on) or on:
    print("right")
if off < on < on:
    print("wrong")
print(not (on or off))
print([i for i in [1, 2] if off and i])
