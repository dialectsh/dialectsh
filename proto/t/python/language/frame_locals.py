# SPDX-License-Identifier: MIT
def outer(n):
    def inner(x):
        nonlocal n
        y = x + n
        yield y
        yield x, y, n, locals()
    return inner, lambda: n

make, read = outer(3)
g = make(2)
f = g.gi_frame
p = f.f_locals
print(f.f_back, p.copy(), type(p).__name__, p is f.f_locals)
p['x'] = 5
p['n'] = 7
print(read(), next(g), f is g.gi_frame, p.copy())
p.update({'x': False, 'y': 9, 'extra': 42})
print(p.get('missing', False), p.setdefault('extra', 0), p.keys(), p.items())
print(next(g), p.pop('extra'), 'extra' in p, p == p.copy())
for key in ['x', 'gone']:
    try:
        del p[key]
    except Exception as e:
        print(type(e).__name__)
g.close()
print(g.gi_frame, f.f_back)

def inspect_parent():
    try:
        raise ValueError()
    except Exception as exc:
        f = exc.__traceback__.tb_frame
    caller = f.f_back
    print(caller.f_code.co_name, caller.f_back.f_locals is globals())
    caller.f_locals["changed"] = 21
    return f

def run():
    changed = None
    snapshot = locals()
    here = inspect_parent()
    print(changed, snapshot["changed"], here.f_back.f_locals["changed"])

run()

def expression():
    yield from (i for i in [3, 5])

e = expression()
print(e.gi_frame.f_locals.copy(), next(e))
print(e.gi_yieldfrom.gi_code.co_flags, list(e.gi_yieldfrom.gi_frame.f_locals))
e.close()
print(e.gi_frame is None)

async def pending(number):
    return number

coro = pending(4)
print(coro.cr_frame.f_locals.copy())
coro.cr_frame.f_locals["number"] = 8
try:
    coro.send(None)
except StopIteration as exc:
    print(exc.value)

def genexpr(x):
    return (x + y for y in range(2))

g = genexpr(10)
print(g.gi_frame.f_locals.keys())
g.gi_frame.f_locals["x"] = 30
print(next(g), g.gi_frame.f_locals.keys(), next(g))
g = genexpr(10)
g.gi_frame.f_locals[".0"] = iter([8, 9])
print(list(g))

def original():
    yield 1

original.__name__ = "renamed"
original.__qualname__ = "alias.renamed"
g = original()
print(g.__name__, g.__qualname__)
g.__name__ = "instance"
print(g.__name__, original.__name__)
f = type(original)(original.__code__, globals(), "new")
print(f().__name__, f().__qualname__)
