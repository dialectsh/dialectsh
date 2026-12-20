# SPDX-License-Identifier: MIT
def producer(x):
    yield x
    yield x*2

def replacement(a):
    yield a+5

g = producer(7)
producer.__code__ = replacement.__code__
print(list(g), list(producer(2)))

def many(*,k): return k
try: print(type(many)(many.__code__,globals(),kwdefaults={'k':1})())
except Exception as exc: print(type(exc).__name__)

def plain(): return 42
x = type(plain)(plain.__code__, {}, closure=())
print(x.__closure__, x())

def capture(w):
    def make(x):
        def final(): return x + w
        return final
    return make
def binary(x):
    return lambda: x

c = type(capture)(capture(0).__code__, {}, closure=binary(20).__closure__)
f = c(5)
print(f(), f.__code__.co_freevars)
print(f.__closure__[0] is c.__closure__[0])
g = {}
u = compile("try: raise ValueError\nexcept Exception as e: tb = e.__traceback__", "example.py", "exec")
exec(u,g)
print(g["tb"].tb_frame.f_code is u)

def keyword(a=1,*,b=2):
    return a,b

for bad in [None, False, 7]:
    try: keyword.__code__=bad
    except Exception as exc: print(type(exc).__name__)

def base(x):
    y = 2
    def inner():
        nonlocal x, y
        y += 1
        x *= 2
        return lambda: (x, y)
    return inner

def shell(a):
    def nest(b):
        def read():
            return a,b
        return read
    return nest(20)
a = shell(4)
b = base(5)
a.__code__ = b.__code__
c = a()
print(c(), a()(), c.__closure__[1] is a.__closure__[1])
print(b()())
b.__code__ = shell(None).__code__
print(b())
def zero():
    return __name__, globals(), eval("x")
v = {"x":7, "__name__":"dynamic"}
name, own, result = eval(zero.__code__, v)
print(name, own is v, result)
class Parent:
    def greet(self): return "Hello"
class Child(Parent):
    def greet(self):
        return super().greet() + "!"
f = Child.greet
g = type(f)(f.__code__, globals(), closure=f.__closure__)
print(g(Child()))

class Cells(tuple):
    pass

source = binary(6)
marked = Cells(source.__closure__)
clone = type(source)(source.__code__, globals(), closure=marked)
print(clone(), clone.__closure__ is marked)
try:
    exec(source.__code__, globals(), closure=marked)
except TypeError:
    print("exact tuple required")
