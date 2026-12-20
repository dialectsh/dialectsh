# SPDX-License-Identifier: MIT
import inspect

class Example:
    def foo(self):
        return (
            3
        )
        # inside
      # outside

items = [
    lambda a: (
        a + 1
    ),
    None,
]
for obj in (Example.foo, items[0]):
    print(repr(inspect.getsource(obj)))
