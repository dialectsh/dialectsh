# SPDX-License-Identifier: MIT
from _pickle import Pickler, Unpickler
from io import BytesIO
buf = BytesIO()
Pickler(buf, 4).dump([1, 2])
buf.seek(0)
print(Unpickler(buf).load())
