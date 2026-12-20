# SPDX-License-Identifier: MIT
import inspect
class Action:
    __text_signature__ = "(name, /, *, active=False)"
    def __call__(self, *args, **kwargs): pass
a = Action()
print(inspect.signature(a))
a.__text_signature__ = "(x, y=1)"
print(inspect.signature(a))
