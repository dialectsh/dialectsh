# SPDX-License-Identifier: MIT
import pickle, io

class Writer(pickle.Pickler):
    pass

writer = Writer(io.BytesIO())
writer.dump(object())
writer.reducer_override = None
try:
    writer.dump(object())
except TypeError as exc:
    print(type(exc).__name__)
