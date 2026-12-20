# SPDX-License-Identifier: MIT
class Base:
    def label(self):
        return "base"
class Child(Base):
    def label(self):
        return super().label() + "!"
print(Child().label())
