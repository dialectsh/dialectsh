# SPDX-License-Identifier: MIT
class Base:
    @classmethod
    def name(cls):
        return cls.__name__


class Mid(Base):
    @classmethod
    def name(cls):
        return "mid:" + super().name()


class Leaf(Mid):
    pass


print(Leaf.name())


def renamed(cls):
    return "new:" + cls.__name__


Base.name = classmethod(renamed)
print(Leaf().name())
