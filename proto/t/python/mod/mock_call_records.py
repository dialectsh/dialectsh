# SPDX-License-Identifier: MIT
from unittest.mock import ANY, MagicMock, call

class Unequal:
    def __eq__(self, value):
        return False

m = MagicMock()
m()[2]
print(m.mock_calls == [call(), call().__getitem__(2)])
print(call(Unequal()) == call(ANY))
m.reset_mock()
m.first("x" * 60)
m.second("y" * 20)
print(m.mock_calls)
