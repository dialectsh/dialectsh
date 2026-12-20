# SPDX-License-Identifier: MIT
import builtins
print(eval("sum([1, 2])", {"__builtins__": builtins}))
def left(a=10):
    """First"""
    return a+2

def right(n):
    """Second"""
    return n + offset

offset = 9
left.__code__ = right.__code__
print(left(), left.__name__, left.__doc__, left.__code__ is right.__code__)
fn = type(left)(right.__code__, {"offset": 4}, "renamed", (16,))
print(fn(), fn.__name__, fn.__doc__, fn.__qualname__, fn.__module__)
print(type(left), type(left).__name__, isinstance(left, type(right)))

def capture(n):
    def get(): return n
    return get

def change(value):
    def set_value():
        nonlocal value
        value += step
        log.append(value)
        def read(): return value
        return read
    return set_value

get = capture(5)
original = change(30)
cell = get.__closure__[0]
other = {"step": 3, "log": []}
exec(original.__code__, other, closure=get.__closure__)
print(get(), other['log'])
clone = type(original)(original.__code__, other, closure=(cell,))
read = clone()
print(get(), read(), other["log"], read.__closure__[0] is cell)
step = 15
log = []
get.__code__ = original.__code__
read2 = get()
print(log, read(), read2(), read2.__closure__[0] is cell)

def expression():
    return globals()["answer"]
print(eval(expression.__code__, {"answer": 42}))
for func in [lambda: exec(original.__code__), lambda: eval(original.__code__),
             lambda: exec(original.__code__, closure=(42,)),
             lambda: exec(original.__code__, closure=()),
             lambda: type(left)(original.__code__, {}, closure=()),
             lambda: setattr(left, "__code__", original.__code__)]:
    try: func()
    except Exception as e: print(type(e).__name__)
