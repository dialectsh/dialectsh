# SPDX-License-Identifier: MIT
import inspect


def scale(value: int) -> int:
    """Scale a value."""
    return value * 2


for descriptor in (classmethod, staticmethod):
    method = descriptor(scale)
    print(method.__name__, method.__qualname__, method.__doc__)
    print(method.__annotations__ is scale.__annotations__, inspect.unwrap(method) is scale)
    try:
        method.__wrapped__ = None
    except AttributeError:
        print("read only")
    print(inspect.unwrap(descriptor) is descriptor, inspect.signature(descriptor))
