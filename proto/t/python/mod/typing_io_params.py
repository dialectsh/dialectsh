# SPDX-License-Identifier: MIT
from typing import IO, TextIO, BinaryIO, AnyStr

print(IO.__parameters__ == (AnyStr,))
for cls in (TextIO, BinaryIO):
    print(issubclass(cls, IO), cls.__parameters__)
print(IO[str].__origin__ is IO)
