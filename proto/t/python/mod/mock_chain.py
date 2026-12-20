# SPDX-License-Identifier: MIT
from unittest.mock import Mock, call

m = Mock()
m.open("x").read(2, raw=True)
chain = call.open("x").read(2, raw=True).call_list()
print(list(chain), chain == m.mock_calls)
print(type(m.mock_calls).__name__, type(m.open.call_args_list).__name__)
m.reset_mock()
print(list(m.method_calls), list(m.open.mock_calls))
from unittest.mock import NonCallableMock

n = NonCallableMock()
n.f(1)
n.g(2)
print(call.f(1) in n.mock_calls, [call.f(1), call.g(2)] in n.mock_calls)
print(list(call.x().__int__().call_list()))
