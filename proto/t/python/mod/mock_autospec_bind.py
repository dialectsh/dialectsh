# SPDX-License-Identifier: MIT
import inspect
from unittest.mock import create_autospec

def send(data, /, *, mode="text"):
    pass

mock = create_autospec(send, return_value=3)
print(inspect.signature(mock))
for bad in (lambda: mock(), lambda: mock(data=0), lambda: mock(1, 2)):
    try:
        bad()
    except TypeError:
        print(mock.call_count)
print(mock(7, mode="raw"), mock.call_count)

class Handler:
    def __call__(self, value):
        pass

handler = create_autospec(Handler, instance=True)
print(inspect.signature(handler))
handler(2)
print(handler.call_count)
