# SPDX-License-Identifier: MIT
import pickle
from io import BytesIO

class Resolver(pickle.Unpickler):
    def persistent_load(self, key):
        return "resolved:" + key

for raw in (b"Pabc\n.", b"P\xff\n."):
    try:
        print(Resolver(BytesIO(raw)).load())
    except pickle.UnpicklingError as exc:
        print(exc)
