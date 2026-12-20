# SPDX-License-Identifier: MIT
import pickle, io
class Reader(pickle.Unpickler):
    def find_class(self, module, name):
        print(module, name)
        return super().find_class(module, name)
print(Reader(io.BytesIO(pickle.dumps(len))).load() is len)
class Broken:
    __reduce_ex__ = None
try:
    pickle.dumps(Broken())
except TypeError:
    print("disabled")
