# SPDX-License-Identifier: MIT
from enum import StrEnum
class Mixin:
    pass
class Names(Mixin, StrEnum):
    title = 'heading'
    body = 'text'
print(Names.title, Names.body.title())
try:
    class Invalid(StrEnum):
        count = 4
except TypeError as exc:
    print(exc)
