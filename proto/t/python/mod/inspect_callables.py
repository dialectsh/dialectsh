# SPDX-License-Identifier: MIT
import inspect as i
def f(a: int, /, b=False, *args, c: str="hi", **kw) -> bool:
    """  Doc
      details
    """
    return True
s = i.signature(f)
print(s, i.Parameter.empty is i.Signature.empty)
print([(p.name,p.kind.name) for p in s.parameters.values()])
x = s.bind(1,2,3,z=4)
x.apply_defaults()
print(x.arguments, x.args, x.kwargs)
print(s.bind_partial(c=False))
print(i.getfullargspec(f))
print(i.getdoc(f), i.getsource(f).strip().endswith("True"))
print(i.getmodule(f).__name__, i.getfile(f).endswith(".py"))
print(i.stack(0)[0].function, i.currentframe().f_code.co_name)
class C:
    def g(self, *, y=1): pass
print(i.signature(C().g),i.ismethod(C().g),i.isbuiltin(len))
print([n for n,v in i.getmembers(C,i.isfunction)])
print(i.Signature([i.Parameter('a',i.Parameter.POSITIONAL_ONLY)]))
def annotated(x: 'int'): pass
def wrapper(*args, **kw): pass
wrapper.__wrapped__ = annotated
print(i.unwrap(wrapper) is annotated, i.signature(wrapper, eval_str=True))
print(i.Signature.from_callable(f) == s, hash(s) == hash(s.replace()))
try: s.bind_partial(a=4)
except TypeError as e: print(e)
async def coro(): pass
def gen(): yield
print(i.iscoroutinefunction(coro), i.isgenerator(gen()), i.isclass(C), i.isroutine(f))
print(i.getmro(C) == (C, object), i.ismodule(i), i.isabstract(C))
