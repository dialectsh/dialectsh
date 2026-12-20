# SPDX-License-Identifier: MIT
events = []
def resolve(name, result):
    events.append(name)
    return result

type Deferred[T: resolve("bound", Later) = resolve("default", Later)] = resolve("alias", Later)
param, = Deferred.__type_params__
print(param.has_default(), events)
for obj, key in [(Deferred, "__value__"), (param, "__bound__"), (param, "__default__")]:
    try:
        getattr(obj, key)
    except NameError:
        print("not yet", key)
Later = int
print(Deferred.__value__, param.__default__, param.__bound__, events)
Later = bytes
print(Deferred.__value__, param.__default__, param.__bound__, events)

type Recursive = list[Recursive]
print(Recursive.__value__, Recursive.__value__.__args__[0] is Recursive)
try:
    Recursive[int]
except TypeError:
    print("no parameters")

def outer():
    class Scope[T]:
        type A = tuple[thing, T, other]
        type B = late
        thing = int
    other = float
    return Scope

X = outer()
X.thing = str
X.late = False
print(X.A.__value__, X.B.__value__)
type = 1
print(type)
