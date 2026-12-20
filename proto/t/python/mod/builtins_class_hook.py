# SPDX-License-Identifier: MIT
import builtins

original = builtins.__build_class__
def record(body, name, *bases, **kw):
    print(name, body.__name__, len(bases))
    return original(body, name, *bases, **kw)

builtins.__build_class__ = record
try:
    class Sample(object):
        x = 7
finally:
    builtins.__build_class__ = original
print(Sample.x)
