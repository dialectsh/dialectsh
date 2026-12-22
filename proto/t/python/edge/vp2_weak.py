# SPDX-License-Identifier: MIT
import weakref


class Item:
    def __init__(self):
        self.x = 2

    def __call__(self, value):
        return self.x + value


it = Item()
p = weakref.proxy(it)
p.x = 5
print(it.x, p(value=3), type(p) is weakref.CallableProxyType)
events = []
r = weakref.ref(it, lambda ref: events.append(ref() is None))
try:
    r.__callback__ = None
except AttributeError:
    print("read only")
del it
print(r() is None, events, r.__callback__)
try:
    print(p.x)
except ReferenceError as exc:
    print(exc)

item = Item()
one = weakref.ref(item, lambda r: None)
proxy = weakref.proxy(item)
plain = weakref.ref(item)
two = weakref.ref(item, lambda r: None)
print(weakref.proxy(item) is proxy, weakref.getweakrefcount(item))
print([a is b for a, b in zip(weakref.getweakrefs(item), (plain, proxy, two, one))])
print(weakref.getweakrefs(None), weakref.getweakrefcount(1))
print(weakref.ref(len)() is len)
