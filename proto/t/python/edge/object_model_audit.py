# SPDX-License-Identifier: MIT
# Object model, descriptors, metaclasses, super, type parameters, imports and notes.

class MyBytes(bytes):
    pass

class BytesHolder:
    def __bytes__(self):
        return MyBytes(b"hi")

print(MyBytes(BytesHolder()).upper())

class MyStr(str):
    pass

class StrHolder:
    def __str__(self):
        return MyStr("hi")

print(MyStr(StrHolder()).upper())

for expr in (
    "repr(staticmethod.__new__(123, lambda: 1))",
    "property.__get__(123, object(), object)",
    "staticmethod.__get__(123, None, object)",
    "classmethod.__get__(123, None, object)",
    "property.getter(123, lambda x: x)",
):
    try:
        eval(expr)
    except TypeError:
        print("bad_receiver", expr)

import __future__
Mod = type(__future__)
try:
    Mod.__getattr__(123, "foo")
except AttributeError:
    print("mod_getattr_attrerr")

class NewCheck:
    def __new__(cls):
        return super().__new__(cls)

nc = NewCheck()
print(type(NewCheck.__dict__["__new__"]).__name__, type(nc.__new__(NewCheck)).__name__)

class MetaDesc(type):
    def __get__(cls, obj, owner=None):
        return ("got", owner.__name__)

    def __set_name__(cls, owner, name):
        cls.named = (owner.__name__, name)

class DescClass(metaclass=MetaDesc):
    pass

class Host:
    x = DescClass

print(getattr(DescClass, "named", None), Host().x)

class Mixin:
    def __getitem__(cls, key):
        return f"got {key}"

    def __len__(cls):
        return 42

class MixMeta(type, Mixin):
    pass

class MixHost(metaclass=MixMeta):
    pass

print(len(MixHost), MixHost["hi"])

init_log = []
class InitMeta(type):
    def __init__(cls, name, bases, ns):
        init_log.append(name)
        super().__init__(name, bases, ns)

class InitBase(metaclass=InitMeta):
    pass

InitSub = type("InitSub", (InitBase,), {})
print(init_log, type(InitSub) is InitMeta)

class MroMeta(type):
    def mro(cls):
        return [cls, object]

class MroA:
    x = 1

class MroB(MroA, metaclass=MroMeta):
    pass

print([c.__name__ for c in MroB.__mro__], hasattr(MroB, "x"))

class Plain:
    pass

try:
    Plain.__class__ = 123
except TypeError:
    print("class_assign_rejected")

class SuperBase:
    x = 1

    def m(self):
        return 42

class SuperSub(SuperBase):
    x = 2

    def m1(self):
        return [super().m() for _ in [1]]

    def m2(self):
        s = super
        return s().m()

sup = super(SuperSub, SuperSub())
print(isinstance(sup, super), sup.__thisclass__ is SuperSub, sup.__class__ is super)
print(super(SuperSub).__get__(SuperSub(), SuperSub).x)
print(type(super(int, 1).__repr__()))
print(SuperSub().m1(), SuperSub().m2())

class MyProp(property):
    pass

def prop_fn(self):
    """doc from f"""
    return 1

p = property(prop_fn)
print(repr(p.__doc__), p.fget is prop_fn, p.__get__(object()))
mp = MyProp(prop_fn)
mp.__doc__ = "updated"
print(repr(mp.__doc__))

sm = staticmethod(lambda x: x + 1)
print(sm(5))
cm = classmethod(lambda cls: cls.__name__)
print(cm.__get__(Plain())(), cm.__get__(Plain(), None)())

class BaseA:
    x = 1

class BaseB:
    x = 2

class Rebased(BaseA):
    pass

Rebased.__bases__ = (BaseB,)
print(Rebased().x, [c.__name__ for c in Rebased.__mro__])

class SolidB(int):
    pass

class SolidC(Plain, SolidB):
    pass

print(SolidC.__base__.__name__)

meta_writes = []
class ShadowMeta(type):
    __name__ = "SHADOW"

    def __setattr__(cls, name, val):
        meta_writes.append(name)
        super().__setattr__(name, val)

class Shadowed(metaclass=ShadowMeta):
    pass

_ = Shadowed.__annotations__
print(meta_writes, Shadowed.__name__)

class MyTuple(tuple):
    pass

Dyn = type(MyStr("Foo"), MyTuple((object,)), {MyStr("x"): 42})
print(Dyn.__name__, Dyn.x)
ns = {"__name__": "custom_mod"}
exec("D = type('D', (), {})", ns)
print(ns["D"].__module__)
try:
    type.__setattr__(Plain, 123, 1)
except TypeError:
    print("type_setattr_typeerr")

print(object.__init__(1), object.__getattribute__(1, "real"))

class ProxyHost:
    a = 1

mp_dict = ProxyHost.__dict__
print((mp_dict | {"b": 2})["b"], list(reversed(mp_dict))[-1])
class MyDict(dict):
    pass
print(type(mp_dict)(MyDict(k=1))["k"])

b_dict = MyDict(__builtins__.__dict__ if hasattr(__builtins__, "__dict__") else __builtins__)
imp_ns = {"__builtins__": b_dict}
exec("import __future__; x = __future__.annotations", imp_ns)
print(type(imp_ns["x"]).__name__)

class FakeMod:
    __all__ = [MyStr("foo")]
    foo = 123
star_ns = {"__builtins__": {"__import__": lambda *a, **kw: FakeMod()}}
exec("from fake import *", star_ns)
print(star_ns.get("foo"))

class GenericPS[**P]:
    pass

def check_ps[T]():
    alias = GenericPS[[T, int]]
    print(alias.__parameters__, alias[str])

check_ps()

def check_ps_attrs[**P]():
    return (P.args, P.kwargs)

print(check_ps_attrs())

try:
    class BadGeneric[*Ts = *tuple[int, str], U = bool]:
        pass
except TypeError:
    print("default_after_tvt_typeerr")

def make_cell(v):
    x = v
    return (lambda: x).__closure__[0]

print(make_cell(1) < make_cell(2), make_cell(2) <= make_cell(2), make_cell(3) > make_cell(2))

try:
    compile("1", "a\x00b", "eval")
except ValueError:
    print("compile_null_valerr")

seen_attrs = []
class AttrLog:
    def __setattr__(self, name, val):
        seen_attrs.append(type(name).__name__)

setattr(AttrLog(), MyStr("b"), 2)
print(seen_attrs)

class NoteExc(Exception):
    __notes__ = ["cls_note"]

ne = NoteExc("x")
ne.add_note("inst_note")
print(ne.__notes__, NoteExc.__notes__)
