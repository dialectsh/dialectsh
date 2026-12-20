# SPDX-License-Identifier: MIT
from unittest.mock import Mock

obj = Mock()
del obj.missing
print(hasattr(obj, "missing"))
try:
    del obj.missing
except AttributeError:
    print("already deleted")
obj.missing = Mock()
obj.missing()
del obj.missing
obj.reset_mock()
print(hasattr(obj, "missing"))
obj.missing = False
print(obj.missing)

from unittest.mock import MagicMock
magic = MagicMock()
del magic.__getitem__
try:
    magic[1]
except TypeError:
    print("no indexing")
