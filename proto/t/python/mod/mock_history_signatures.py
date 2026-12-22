# SPDX-License-Identifier: MIT
from unittest.mock import Mock, create_autospec, call

class Store:
    def get(self, name, count=1):
        pass

mock = create_autospec(Store)
mock.get("k", count=2)
mock.assert_has_calls([call.get("k", 2)])
f = Mock(spec=lambda x: None)
f(x=1)
f.assert_has_calls([((1,), {})])
try:
    f.assert_has_calls([call(1, 2)])
except AssertionError as exc:
    print(type(exc.__cause__).__name__, str(exc))
