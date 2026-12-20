# SPDX-License-Identifier: MIT
import pickle
from typing import NewType
from unittest.mock import sentinel

Code = NewType('Code', str)
print(Code, Code.__module__)
for obj in (Code, sentinel, sentinel.token):
    print(all(pickle.loads(pickle.dumps(obj, p)) is obj for p in range(6)))
