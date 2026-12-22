# SPDX-License-Identifier: MIT
from unittest.mock import Mock

def convert(value):
    pass

mock = Mock(spec=convert)
mock(3)
mock(4)
for check in (mock.assert_called_once, mock.assert_called_once_with, mock.assert_any_call, mock.assert_called_with):
    try:
        check()
    except AssertionError as error:
        print(error, type(error.__cause__).__name__)
