# SPDX-License-Identifier: MIT
from types import ModuleType
m = ModuleType("sample")
for name in ("renamed", None):
    m.__name__ = name
    try:
        m.missing
    except AttributeError as exc:
        print(exc)
