# SPDX-License-Identifier: MIT
from enum import Enum
class Code(Enum):
    YES = 'yes'
    @classmethod
    def _missing_(cls, value):
        if value == 'Y':
            return cls.YES
        return value
print(Code('Y'))
try:
    Code('X')
except TypeError as exc:
    print(type(exc.__context__).__name__)
