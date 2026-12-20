# SPDX-License-Identifier: MIT
"""Compile once, then run in several Python namespaces."""
unit = compile("total = seed + step\ndef read():\n    return seed, total\n", "recipe.py", "exec")
print(unit.co_name, unit.co_filename)
one = {"seed": 1, "step": 3}
two = {"seed": 4, "step": 7}
for env in (one, two):
    print(exec(unit, env), env["total"])
    fn = env["read"]
    print(fn.__globals__ is env, fn.__code__.co_filename, fn())
one["total"] = 31
print(one["read"](), two["read"]())

expr = compile("lambda factor=2: base * factor", "factory", "eval")
g = {"base": 3}
f = eval(expr, g)
g["base"] = 5
print(f(), f(7), eval("  1, False, None  "), exec(expr, g))
print(eval(compile("result = 8", "name", "exec"), g), g["result"])
print(eval(b"4 + 8", globals=g))
print(eval("globals() is locals()", g), eval("globals() is locals()", g, {}))

class Prepared(dict):
    def __missing__(self, key):
        if key == "injected":
            return 9
        raise KeyError(key)

l = Prepared(base=7)
exec("global x\nx = 2\ny = base + injected\ndef get(): return base", globals=g, locals=l)
print(g["x"], l["y"], l["get"](), "x" in l, "y" in g)
print(eval("base", g, l))
exec("del y", g, l)
print("y" in l)

def enclosing(v):
    x = 5
    exec("x=2; z=3")
    print(x, eval("x + v"), "z" in locals())
    saved = locals()
    exec("x=7", globals(), saved)
    print(x, eval("x", globals(), saved))

enclosing(13)
class Demo:
    x = 2
    exec("y = 3 + x")
    z = eval("x*y")
print(Demo.y, Demo.z)
