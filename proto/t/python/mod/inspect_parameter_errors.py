# SPDX-License-Identifier: MIT
import inspect

for key in (None, 42):
    try:
        inspect.Parameter(key, inspect.Parameter.KEYWORD_ONLY)
    except TypeError as exc:
        print(exc)
try:
    inspect.signature(lambda *, limit: limit).bind()
except TypeError as exc:
    print(exc)
