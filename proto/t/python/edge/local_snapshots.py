# SPDX-License-Identifier: MIT
print(locals() is globals(), vars() is globals())
globals()["answer"] = 42
print(answer)
g = globals()
answer = 7
print(g["answer"])
del g["answer"]
try:
    print(answer)
except NameError:
    print("deleted")

class Meta(type):
    @classmethod
    def __prepare__(mcls, name, bases):
        return {"seed": 7}

class Example(metaclass=Meta):
    print(vars() is locals(), locals()["seed"])
    locals()["a"] = seed
    print(a)
    print([list(locals()) for i in [3]])

def outer(free):
    def inner(a, *args, b=1, **kw):
        "doc"
        nonlocal free
        x = 2
        y = 4
        alias = locals
        print(list(alias()))
        copy = alias()
        del y
        free += 1
        copy["a"] = 80
        print(a, copy["free"], vars()["free"], "y" in locals())
        print([(locals()["x"], locals()["i"]) for x in [9] for i in [4]])
        print(x, "i" in vars())
        print(next(list(locals()) for k in range(1) if free))
        return lambda: x
    print(inner.__doc__, inner.__globals__ is g)
    return inner(3, 5, b=8, extra=7)

print(outer(9)())
print([list(locals()) for i in [3]])

def untouched():
    never: (lambda: 7)
    a = 1
    [v for v in [2]]
    b = 2
    print(locals())

print(untouched.__code__.co_varnames, untouched.__code__.co_nlocals)
untouched()
