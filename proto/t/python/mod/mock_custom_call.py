# SPDX-License-Identifier: MIT
from unittest.mock import Mock

class Receiver(Mock):
    def __call__(self, value):
        self._increment_mock_call(value)
        return self._mock_call(value)

m = Receiver(side_effect=lambda n: n + 1)
print(m(3), m.mock_calls, vars(m)["_mock_methods"])
