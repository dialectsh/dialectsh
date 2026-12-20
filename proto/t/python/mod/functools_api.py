# SPDX-License-Identifier: MIT
import functools as f
print(f.reduce(lambda a,b: a+b, range(5)), f.partial(pow,2)(5))
@f.lru_cache(2)
def square(x):
    return x*x
print(square(3), square(3), square(2), square(4), tuple(square.cache_info()))
@f.wraps(square)
def wrapped(n):
    return square(n)
print(wrapped.__name__, wrapped(3))
@f.total_ordering
class X:
    def __init__(self,x): self.x=x
    def __lt__(self,o): return self.x < o.x
    def __eq__(self,o): return self.x == o.x
    @f.cached_property
    def value(self): return self.x
x=X(3)
print(x>=X(3),x>X(2),x.value)
x.x=9
print(x.value, sorted([1,3,2],key=f.cmp_to_key(lambda a,b:b-a)))
@f.singledispatch
def which(x): return 0
@which.register(int)
def integer(x): return 1
print(which(1),which("x"))
@f.cache
def fib(n):
    return n if n < 2 else fib(n-1) + fib(n-2)
assert fib(15) == 610
assert repr(fib.cache_info()) == "CacheInfo(hits=13, misses=16, maxsize=None, currsize=16)"
fib.cache_clear()
assert fib.cache_info().currsize == 0
