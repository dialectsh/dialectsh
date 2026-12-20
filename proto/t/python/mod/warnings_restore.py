# SPDX-License-Identifier: MIT
import warnings
with warnings.catch_warnings(record=True) as seen:
    warnings.simplefilter("always")
    before = warnings.filters[:]
    warnings.simplefilter("ignore")
    warnings.warn("first")
    warnings.filters[:] = before
    warnings.warn("second")
    print([str(w.message) for w in seen])
