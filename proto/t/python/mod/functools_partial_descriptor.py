# SPDX-License-Identifier: MIT
import functools
import inspect
import warnings

class Output:
    __init__ = functools.partial(lambda prefix, value: None, "file")
    emit = functools.partial(str.join, ",")

with warnings.catch_warnings(record=True) as seen:
    warnings.simplefilter("always")
    print(Output.emit(["a", "b"]), len(seen))
    print(Output("a").emit(["c", "d"]), len(seen))
    print(inspect.signature(Output), seen[-1].category.__name__)
