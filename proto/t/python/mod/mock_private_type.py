# SPDX-License-Identifier: MIT
from unittest.mock import Mock, PropertyMock

a, b = Mock(), Mock()
print(type(a) is type(b), isinstance(a, Mock))
type(a).answer = PropertyMock(return_value=42)
print(a.answer, isinstance(b.answer, Mock))
from unittest.mock import MagicMock
print(isinstance(PropertyMock()(), MagicMock))
