# SPDX-License-Identifier: MIT
import inspect

def sample(*args):
    pass

sample.__text_signature__ = "($self, n=2+5, mask=1 | 4 | 16)"
print(inspect.signature(sample))
print(inspect._signature_strip_non_python_syntax("($self, /,\n  name = 'x')"))
