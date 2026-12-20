# SPDX-License-Identifier: MIT
class Meta(type):
    def __new__(mcls, name, bases, namespace):
        global original
        original = namespace["__classcell__"]
        return super().__new__(mcls, name, bases, namespace)

class A(metaclass=Meta):
    def a(self):
        return __class__
    def b(self):
        return __class__

cell = A.a.__closure__[0]
print(cell is original, A.b.__closure__[0] is cell, cell.cell_contents is A)
print(A.a.__get__(None, A) is A.a)
a = A()
print(A.a.__get__(a).__self__ is a)
cell.cell_contents = False
print(a.a(), a.b())
cell.cell_contents = A
print(a.a() is A)

fs = [lambda: i for i in [3, 4]]
print(fs[0].__closure__[0] is fs[1].__closure__[0])
fs[0].__closure__[0].cell_contents = 7
print(fs[1]())
