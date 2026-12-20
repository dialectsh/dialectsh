# SPDX-License-Identifier: MIT
class Field:
    def __get__(self, obj, owner):
        if obj is None:
            return owner.__name__
        return obj.stored

    def __delete__(self, obj):
        obj.stored = "deleted"


class Parent:
    field = Field()


class Child(Parent):
    pass


obj = Child()
obj.stored = "present"
print(Child.field)
print(obj.field)
del obj.field
print(obj.field)
