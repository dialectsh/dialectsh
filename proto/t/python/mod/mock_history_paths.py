# SPDX-License-Identifier: MIT
from unittest.mock import Mock, call

m = Mock(spec=lambda: None)
m()
try:
    m.assert_has_calls([call.save()])
except AssertionError:
    print("different calls")
