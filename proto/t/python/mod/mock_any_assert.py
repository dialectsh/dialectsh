# SPDX-License-Identifier: MIT
from unittest.mock import ANY, Mock, call

class Value:
    def __eq__(self, other):
        return False

m = Mock()
m(Value())
m.assert_called_with(ANY)
m.assert_has_calls([call(ANY)])
print(m.call_count)
