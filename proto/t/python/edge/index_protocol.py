# SPDX-License-Identifier: MIT
class Index:
    def __init__(self, value):
        self.value = value

    def __index__(self):
        print("index", self.value)
        return self.value


class Target:
    def __getitem__(self, key):
        return key.start, key.stop, key.step


data = [1, 2, 3, 4]
print(data[Index(-1)])
print(data[Index(1):Index(4):Index(2)])
print(Target()[2::3])
print(range(1, 5, 2).start, range(1, 5, 2).stop, range(1, 5, 2).step)
print(range(0, 3, 2) == range(0, 4, 2))
