# SPDX-License-Identifier: MIT
import os
print(repr(os.environ) == 'environ(' + repr(dict(os.environ)) + ')')
key = 'DSH_NOT_IN_ENV'
while key in os.environ:
    key += '_'
try:
    del os.environ[key]
except KeyError as exc:
    print(exc.args[0] is key, exc.__suppress_context__)
