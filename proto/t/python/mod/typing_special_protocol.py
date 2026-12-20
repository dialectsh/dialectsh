# SPDX-License-Identifier: MIT
import typing as t

@t.runtime_checkable
class Size(t.Protocol):
    def __len__(self): ...

class Number:
    def __index__(self):
        return 2

for proto in (Size, t.SupportsInt, t.SupportsBytes, t.SupportsIndex,
              t.SupportsRound, t.SupportsAbs, t.SupportsFloat, t.SupportsComplex):
    print(sorted(t.get_protocol_members(proto)))
    print([isinstance(x, proto) for x in (2, 1.0, b"", [], Number(), 1j)])

import inspect

class Pattern(t.Protocol):
    __match_args__ = ("value",)
    value: int

print(sorted(t.get_protocol_members(Pattern)))
print(inspect.signature(t.SupportsComplex.__complex__))
print(list(inspect.signature(t.SupportsRound.__round__).parameters))
