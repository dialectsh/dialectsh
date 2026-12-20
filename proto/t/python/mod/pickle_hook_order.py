# SPDX-License-Identifier: MIT
import pickle, io
class A: pass
class B: pass
class Writer(pickle.Pickler):
    dispatch_table = {A: lambda x: (int, ('4',)), B: lambda x: (int, ('3',))}
    def persistent_id(self, x):
        if x is None: return 'key'
    def reducer_override(self, x):
        if isinstance(x, B): return (str, ('hello',))
        return NotImplemented
class Reader(pickle.Unpickler):
    def persistent_load(self, key): return key.upper()
for p in range(6):
    f = io.BytesIO()
    Writer(f, p).dump([None, A(), B()])
    f.seek(0)
    print(Reader(f).load())
