# SPDX-License-Identifier: MIT
class Meta(type):
    def __hash__(cls):
        return 1

    def __eq__(cls, other):
        return True

class A(metaclass=Meta):
    pass

class B(metaclass=Meta):
    pass

print(list[A] == list[B], hash(list[A]) == hash(list[B]), list[B] in {list[A]})

class Unhashable(type):
    __hash__ = None

class C(metaclass=Unhashable):
    pass

try:
    hash(list[C])
except TypeError:
    print("unhashable")

class D:
    def __set_name__(self, owner, name):
        print(name)
        owner.b = None

class E:
    a = D()
    b = D()

print(E.b)

class Prepared(type):
    @classmethod
    def __prepare__(mcls, name, bases):
        return {"seed": 20}

    def __bool__(cls):
        return False

def factory(seed):
    class Inner(metaclass=Prepared):
        result = seed
        def read(self):
            return seed
    return Inner

inner = factory(7)
print(inner.result, inner().read(), bool(inner), not inner)
