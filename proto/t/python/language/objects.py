# SPDX-License-Identifier: MIT
class A:
    label = "old"

    def path(self):
        return "A"

    def __len__(self):
        return 7


class B(A):
    def path(self):
        return "B" + super().path()


class C(A):
    def path(self):
        return "C" + super(C, self).path()


class D(B, C):
    def __init__(self, value):
        self.value = value

    def __call__(self, value):
        return self.value + value

    @property
    def prop(self):
        return self.value

    @prop.setter
    def prop(self, value):
        self.value = value + 1

    @staticmethod
    def twice(value):
        return value + value

    @classmethod
    def inherited(cls):
        return cls.label


d = D(value=10)
print(d.path())
print(d(value=4))
print(d.prop)
d.prop = 20
print(d.prop)
print(d.twice(3))
print(D.twice(4))
print(d.inherited())
print(isinstance(d, A))
print(issubclass(D, C))
print(isinstance(A(), D))
print(len(d))
def own_length():
    return 99


d.__len__ = own_length
print(d.__len__())
print(len(d))
A.label = "new"
print(D.inherited())
del A.label
try:
    d.label
except AttributeError:
    print("deleted")


class Descriptor:
    def __get__(self, instance, owner):
        if instance is None:
            return owner.__name__
        return "descriptor"


A.field = Descriptor()
d.field = "instance"
print(D.field)
print(d.field)


def descriptor_set(self, instance, value):
    instance.value = value


Descriptor.__set__ = descriptor_set
print(d.field)
d.field = 41
print(d.prop)
del Descriptor.__set__
print(d.field)
