# SPDX-License-Identifier: MIT
from unittest.mock import Mock, MagicMock

for cls in (Mock, MagicMock):
    m = cls()
    m.__repr__ = lambda self: "label"
    m.__lt__ = lambda self, n: n > 3
    m.__int__ = Mock(return_value=4)
    print(repr(m), m < 6, int(m), m.mock_calls, m.method_calls)
    try:
        m.__setattr__ = None
    except AttributeError as exc:
        print(exc)
