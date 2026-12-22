# SPDX-License-Identifier: MIT
import pickle
import io

class Record:
    def __reduce__(self):
        return "label\ud800"

value = Record()
globals()["label\ud800"] = value
try:
    pickle.dumps(value, 3)
except (UnicodeEncodeError, pickle.PicklingError):
    print("invalid global")

class References(pickle.Pickler):
    def persistent_id(self, obj):
        return "λ"

try:
    References(io.BytesIO(), 0).dump("entry")
except pickle.PicklingError as exc:
    print(exc)
