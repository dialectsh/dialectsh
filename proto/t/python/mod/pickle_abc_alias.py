# SPDX-License-Identifier: MIT
from collections.abc import Callable
from typing import Union
import pickle
for t in (Callable[[int], str], Union[int, str]):
    print(pickle.loads(pickle.dumps(t)) == t)
