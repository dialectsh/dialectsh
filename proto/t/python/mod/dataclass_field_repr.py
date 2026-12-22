# SPDX-License-Identifier: MIT
from dataclasses import field, MISSING

f = field(default=2, repr=False)
f.type = f
print(type(MISSING).__name__)
print(repr(f).replace(repr(MISSING), "MISSING"))
