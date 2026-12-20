# SPDX-License-Identifier: MIT
import types as t
n = t.SimpleNamespace({"a": 2}, b=False)
print(n, t.MappingProxyType(vars(n))['a'])
m = t.ModuleType("test")
print(m.__name__, m.__doc__)
def f(self): return self.a
print(t.MethodType(f,n)(), isinstance(f,t.FunctionType))
C = t.new_class("C", exec_body=lambda d: d.update(a=4))
print(C.a, t.resolve_bases((C,)) == (C,), t.prepare_class("X")[2])
class D:
    @t.DynamicClassAttribute
    def x(self): return 3
print(D().x, hasattr(D,'x'))
@t.coroutine
def g():
    yield 1
    return 3
async def run():
    return await g()
a = run()
print(isinstance(a, t.CoroutineType), a.send(None))
try: a.send(None)
except StopIteration as e: print(e.value)
print(t.FunctionType(f.__code__, globals())(n))
print(t.resolve_bases((list[int],)) == (list,))
