# SPDX-License-Identifier: MIT
# A repeated initializer shares code, but all globals lookups are per run.
unit = compile("def f(): return x", "src", "exec")
a, b = {"x": 1}, {"x": 2}
exec(unit, a)
exec(unit, b)
print(a["f"].__code__ is b["f"].__code__, a["f"](), b["f"]())
print(unit.co_name, unit.co_qualname)

class Prepared(dict):
    def __getitem__(self, k):
        print("get", k)
        return super().__getitem__(k)
    def __setitem__(self, k, v):
        print("put", k)
        super().__setitem__(k, v)
    def __missing__(self, k):
        if k == "x":
            return 99
        raise KeyError(k)

scope = Prepared()
exec("a=x\ndef f():\n global q\n q=x\n return q+1", scope)
print(scope["a"], scope["f"]())

Function = type(lambda: None)
restricted = {"__builtins__": {"eval": eval, "len": lambda x: 9, "Function": Function}}
exec('def f(): return eval("len([])", {})', restricted)
exec('def g(): return Function((lambda:len([])).__code__, {})()', restricted)
print(restricted["f"](), restricted["g"]())

env = {"x": 3}
f = Function(compile("x + 1", "body", "eval"), env)
print(f(), f.__name__, f.__module__)
Function(compile("y = 6", "body", "exec"), env)()
print(env["y"])

other = {"x": 7}
exec('type A = globals()["x"]\ndef choose[T: globals()["x"] = globals()["x"]](): pass', other)
x = 1
t, = other["choose"].__type_params__
print(other["A"].__value__, t.__bound__, t.__default__)

def outer():
    x = 3
    type Alias[T] = lambda: (T, x)
    return Alias

g = outer().__value__
print(g.__qualname__, g.__code__.co_freevars, g())

class Container:
    type Alias = __class__
    type NS = __classdict__

print(Container.Alias.__value__ is Container)
print(Container.NS.__value__["Alias"] is Container.Alias)

for local in [scope, {}]:
    for text in ["x", "a", "len([])", "(lambda: x)()"]:
        try:
            print(eval(text, scope, local))
        except NameError:
            print("absent")

for text in ["global x\ndel x", "del x", "del a"]:
    try:
        exec(text, scope)
    except NameError:
        print("missing")
print("a" in scope)
