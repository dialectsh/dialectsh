# SPDX-License-Identifier: MIT
import inspect

def paint(x, y): pass
def move(y, x): pass

params = inspect.signature(paint).parameters
print(repr(params))
print(params == inspect.signature(move).parameters)
print(params == dict(reversed(list(params.items()))))
