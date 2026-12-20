# SPDX-License-Identifier: MIT
import pickle

class Box:
    __slots__ = ("value",)

b = Box()
b.value = 42
for protocol in range(3):
    try:
        print(pickle.loads(pickle.dumps(b, protocol)).value)
    except TypeError:
        print("unsupported", protocol)
