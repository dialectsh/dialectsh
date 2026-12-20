# SPDX-License-Identifier: MIT
from collections import UserString, _count_elements
from collections.abc import ByteString
d = {}
_count_elements(d, 'aba')
print(d, str(UserString('hi')), issubclass(bytes, ByteString))
