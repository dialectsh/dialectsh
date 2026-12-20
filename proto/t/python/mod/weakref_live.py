# SPDX-License-Identifier: MIT
import weakref as w
class Item: pass
x = Item()
r = w.ref(x)
w.proxy(x).name = 'a'
d = w.WeakValueDictionary()
d[1] = x
k = w.WeakKeyDictionary()
k[x] = 2
print(r() is x, d[1].name, k[x], x in w.WeakSet([x]))
f = w.finalize(x, str.upper, 'ok')
print(f.alive, f(), f.alive, f())
import gc
y = Item()
r = w.ref(y, lambda ref: print('gone', ref()))
f = w.finalize(y, print, 'final')
del y
gc.collect()
print(r() is None, f.alive)
