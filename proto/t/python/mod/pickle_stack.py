# SPDX-License-Identifier: MIT
import pickle
import io

for reader in (pickle.Unpickler, pickle._Unpickler):
    for data in (b".", b"N(.", b"t."):
        try:
            reader(io.BytesIO(data)).load()
        except Exception as e:
            print(type(e).__name__)

reader = pickle._Unpickler(io.BytesIO(b"Pzero\n."))
reader.persistent_load = str.upper
print(reader.load())
try:
    pickle._Unpickler(io.BytesIO(b"(Nd.")).load()
except IndexError:
    print("missing value")
