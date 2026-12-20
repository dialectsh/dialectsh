# SPDX-License-Identifier: MIT
import pickle
from typing import TypeVarTuple, Unpack

Shape = TypeVarTuple("Shape")
item, = Shape
print(item is Unpack[Shape])
for protocol in range(pickle.HIGHEST_PROTOCOL + 1):
    restored = pickle.loads(pickle.dumps(item, protocol))
    print(restored is item)
