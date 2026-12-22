# SPDX-License-Identifier: MIT
from dataclasses import make_dataclass
cls = make_dataclass('Account', ['name', ('amount', float)])
print(cls.__annotations__)
