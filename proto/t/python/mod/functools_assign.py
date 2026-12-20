# SPDX-License-Identifier: MIT
from functools import wraps, WRAPPER_ASSIGNMENTS
def inner():
    """doc"""
inner.tag = 5
@wraps(inner, assigned=("__doc__",), updated=())
def outer():
    pass
print(WRAPPER_ASSIGNMENTS)
print(outer.__name__, outer.__doc__, hasattr(outer, "tag"))
