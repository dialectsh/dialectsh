# SPDX-License-Identifier: MIT
import inspect

def outer():
    pass

outer.__wrapped__ = None
print(inspect.unwrap(outer))

class Chain:
    @property
    def __wrapped__(self):
        return Chain()

try:
    inspect.unwrap(Chain())
except ValueError as exc:
    print("wrapper loop" in str(exc))
