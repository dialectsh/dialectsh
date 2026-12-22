# SPDX-License-Identifier: MIT
import os, warnings
with warnings.catch_warnings():
    warnings.simplefilter('error', RuntimeWarning)
    try:
        os.fdopen(False)
    except RuntimeWarning as exc:
        print(exc)
