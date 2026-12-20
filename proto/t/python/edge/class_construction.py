# SPDX-License-Identifier: MIT
class Watch:
    def __get__(self, instance, owner):
        return instance.__name__, owner.__name__

    def __set__(self, instance, value):
        instance.last = value


class Tracking(type):
    observed = Watch()

    def __getattribute__(cls, name):
        if name == "answer":
            return 42
        return super().__getattribute__(name)

    def __setattr__(cls, name, value):
        print("set", name)
        super().__setattr__(name, value)

    def __repr__(cls):
        return "view " + cls.__name__


class Model(metaclass=Tracking):
    observed = None

    def __new__(cls, value):
        obj = super().__new__(cls)
        obj.payload = value
        return obj


print(Model.observed)
Model.observed = "new"
print(Model.last, Model.answer, Model, Model(2).payload)
match Model(3):
    case Model(payload=n):
        print(n)


class Skip(type):
    def __new__(mcls, name, bases, namespace):
        namespace.pop("__classcell__")
        return super().__new__(mcls, name, bases, namespace)


try:
    class Lost(metaclass=Skip):
        def read(self):
            return __class__
except RuntimeError:
    print("lost cell")


class Wrong(type):
    @classmethod
    def __prepare__(mcls, name, bases):
        return 42


try:
    class Nope(metaclass=Wrong):
        print("unreachable")
except TypeError:
    print("bad namespace")


def factory():
    class Local:
        def method(self):
            return __class__ is Local
    return Local


local = factory()
print(local.__qualname__, local.method.__qualname__, local().method())
