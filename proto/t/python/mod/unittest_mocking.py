# SPDX-License-Identifier: MIT
from unittest.mock import Mock, MagicMock, patch, call, ANY, DEFAULT
import os

m = Mock(return_value=0)
print(m(1, x=False), m.called, m.call_count, m.call_args)
m.assert_called_once_with(1, x=False)
m.assert_any_call(ANY, x=False)
print(m.call_args.args, m.call_args.kwargs)
m.fetch.return_value = "data"
print(m.fetch("url"), m.mock_calls, m.method_calls)
print(m.mock_calls == [call(1, x=False), call.fetch("url")])
m.assert_has_calls([call.fetch("url"), call(1, x=False)], any_order=[0])
m.reset_mock()
m.assert_not_called()
m.fetch.assert_not_called()
m.side_effect = [False, DEFAULT, ValueError("oops")]
print(m(), m())
try:
    m()
except ValueError as e:
    print(e)
m.side_effect = lambda x: x + 1
print(m(10))
magic = MagicMock()
print(len(magic), bool(magic), list(magic))
with patch("os.getcwd", return_value="here") as get:
    print(os.getcwd())
    get.assert_called_once()
class X:
    n = 2
with patch.object(X, "n", False):
    print(X.n)
print(X.n)
d = {"a": 1}
with patch.dict(d, {"b": 2}, clear=[]):
    print(d)
print(d)
@patch.object(X, "n")
def check(n):
    n.return_value = 10
    print(X.n())
    n.assert_called_with()
check()
print(X.n)
magic.__len__.return_value = 4
magic.__iter__.return_value = [1, 2]
print(len(magic), list(magic))
with magic as handle:
    handle.write("hello")
magic.__exit__.assert_called_once_with(None, None, None)
print(magic.mock_calls[-2:])
try:
    with patch.dict(d, {"c": 3}, clear=True):
        print(d)
        raise RuntimeError()
except RuntimeError:
    print(d)
m.side_effect = [1, 2]
print(m())
m.side_effect = [3]
print(m())
try:
    with patch.object(X, "n", 12, new_callable=Mock):
        print("unexpected")
except ValueError:
    print(X.n)
try:
    with patch.object(X, "missing", create=[]):
        print("unexpected")
except AttributeError:
    print(hasattr(X, "missing"))
