# SPDX-License-Identifier: MIT
class C:
    def __enter__(self): pass
    def __exit__(self, *args): return self
    def __bool__(self): raise TypeError

try:
    with C(): raise ValueError
except TypeError as e:
    print(type(e.__context__).__name__)
