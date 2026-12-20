# SPDX-License-Identifier: MIT
from functools import cached_property
class C:
    @cached_property
    def value(self):
        "info"
        return []
c = C()
print(C.value.__doc__, C.value.attrname, C.value.__get__(c) is c.value)
try:
    C.value.__set_name__(C, 'other')
except TypeError:
    print("conflict")
