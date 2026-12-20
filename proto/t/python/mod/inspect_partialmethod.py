# SPDX-License-Identifier: MIT
from inspect import signature
from functools import partialmethod


class Log:
    def write(self, level, text, *, flush=False):
        pass

    error = partialmethod(write, 3, flush=True)


print(signature(Log.error))
print(signature(Log().error))
