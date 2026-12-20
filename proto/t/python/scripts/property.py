# SPDX-License-Identifier: MIT
class Box:
    width = 4
    @property
    def area(self):
        return self.width**2
b = Box()
b.width = 3
print(b.area, Box().area)
