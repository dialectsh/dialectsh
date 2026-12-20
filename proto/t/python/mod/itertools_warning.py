# SPDX-License-Identifier: MIT
import itertools, warnings
with warnings.catch_warnings():
    warnings.simplefilter("error", DeprecationWarning)
    for it in itertools.count(), itertools.repeat("x"):
        try:
            it.__reduce__()
        except DeprecationWarning:
            print(next(it))
