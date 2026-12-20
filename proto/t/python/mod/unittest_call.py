# SPDX-License-Identifier: MIT
from unittest.mock import _Call
print(_Call(("send", (2,), {"retry": False})))
from copy import deepcopy
from unittest.mock import sentinel
print(deepcopy(sentinel.token) is sentinel.token)
