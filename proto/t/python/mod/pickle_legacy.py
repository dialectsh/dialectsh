# SPDX-License-Identifier: MIT
import pickle
from datetime import date
for raw in (b"S'\\xe9'\n.", b"U\x01\xe9.", b"T\x01\x00\x00\x00\xe9."):
    print(pickle.loads(raw, encoding="latin1"), pickle.loads(raw, encoding="bytes"))
print(date("\x07\xe8\x02\x1d"))
