# SPDX-License-Identifier: MIT
import pickle

class Table(dict):
    pass

for protocol in (0, 3, 5):
    make = pickle.loads(pickle.dumps(Table.fromkeys, protocol))
    print(type(make("ab")).__name__, make("ab", 4))
    translate = pickle.loads(pickle.dumps(bytearray.maketrans, protocol))
    print(translate is bytearray.maketrans)
    for cls in (str, bytes, bytearray):
        try:
            pickle.dumps(vars(cls)["maketrans"], protocol)
        except TypeError:
            print(cls.__name__)
