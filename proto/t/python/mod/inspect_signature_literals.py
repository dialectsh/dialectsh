# SPDX-License-Identifier: MIT
import inspect

def target():
    pass

target.__text_signature__ = "(value=('a,b', ('c',), ()), *, other='x,y')"
sig = inspect.signature(target)
print(sig)
bound = sig.bind()
bound.apply_defaults()
print(bound.arguments)
