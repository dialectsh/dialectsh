# SPDX-License-Identifier: MIT
from types import MappingProxyType

d = {"x": 1}
view = MappingProxyType(d)
print(view, repr(view))
d["y"] = 2
print(view, repr(view))
