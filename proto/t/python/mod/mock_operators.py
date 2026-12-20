# SPDX-License-Identifier: MIT
from unittest.mock import Mock, MagicMock

first, second = Mock(), Mock()
first.__len__ = lambda self: 3
first.__add__ = Mock(return_value=6)
print(len(first), first + 4, first.__add__.call_args)
print(hasattr(second, "__len__"))
m = MagicMock()
print(int(m), complex(m), float(m))
m.__matmul__.return_value = 7
print(m @ 5, m.__matmul__.call_args)
m.__matmul__ = lambda self, x: x + 1
print(m @ 5)
del first.__add__
print(hasattr(first, "__add__"))
m.mock_add_spec(list)
try:
    int(m)
except TypeError:
    print("no int")
first.__hash__ = Mock(return_value=117)
print(hash(first), first.__hash__.call_count)
