# SPDX-License-Identifier: MIT
"""Observe the order of class construction and class/instance dispatch."""


class Namespace(dict):
    def __setitem__(self, key, value):
        print("store", key)
        super().__setitem__(key, value)


class Meta(type):
    @classmethod
    def __prepare__(mcls, name, bases, **kw):
        print("prepare", mcls.__name__, name, len(bases), kw)
        return Namespace(seed=12)

    def __new__(mcls, name, bases, scope, **kw):
        print("new", name, scope["result"], scope["__qualname__"])
        return super().__new__(mcls, name, bases, scope, **kw)

    def __init__(cls, name, bases, scope, **kw):
        print("init", name, kw)
        super().__init__(name, bases, scope)

    def __call__(cls, *args, **kw):
        print("construct", cls.__name__)
        return super().__call__(*args, **kw)

    def __getitem__(cls, index):
        return cls.result + index


class Register:
    def __init_subclass__(cls, *, number, **kw):
        print("subclass", number, cls.__name__)
        super().__init_subclass__(**kw)


class Field:
    def __set_name__(self, owner, name):
        print("field", owner.__name__, name, owner.result)


class Model(Register, metaclass=Meta, number=7):
    "doc"
    result: int = seed + 1
    field = Field()

    def __init__(self):
        self.x = __class__.result


print(type(Model) is Meta, type(Model()) is Model, Model[2], Model.__doc__)
print(Model.__static_attributes__, Model.__init__.__qualname__)
print(Model().x, Model.mro() == [Model, Register, object])


class Other(type):
    pass


class Unrelated(metaclass=Other):
    pass


try:
    class Conflict(Model, Unrelated):
        print("unexpected")
except TypeError:
    print("conflict")


class Dynamic(type):
    def __instancecheck__(cls, instance):
        print("instance", type(instance).__name__)
        return False

    def __subclasscheck__(cls, other):
        return other is int

    def __eq__(cls, other):
        return True


class Root(metaclass=Dynamic):
    pass


class Child(Root):
    pass


print(Root == 0, 0 == Root, 0 != Root)
print(isinstance(Root(), Root), isinstance(Child(), Root), isinstance(1, Root))
print(issubclass(int, Root), issubclass(Child, Root))
print(type(Child) is Dynamic, isinstance(Child, type))


def factory(name, bases, namespace, **kw):
    return name, namespace["answer"], kw


class Value(metaclass=factory, flag=3):
    answer = 42


print(Value)
Built = type("Built", (), {"label": 3})
print(Built().label, Built.__name__, Built.__bases__ == (object,))
