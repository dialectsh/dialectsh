# SPDX-License-Identifier: MIT
import math
import os
from unittest.mock import MagicMock

m = MagicMock()
print(str(m) == repr(m), hash(m) == object.__hash__(m))
m.__eq__.return_value = True
print(m == 7, m.__eq__.called)
m.__trunc__.return_value = 8
print(math.trunc(m), isinstance(os.fspath(m), str))
m.reset_mock(return_value=True)
print(m.__str__.called, str(m) == repr(m), type(hash(m)).__name__)
w = MagicMock(wraps={"x": 1})
print(w.get("x"), isinstance(w["x"], MagicMock))
