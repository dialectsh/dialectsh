# SPDX-License-Identifier: MIT
import unittest
import warnings

t = unittest.TestCase()
with warnings.catch_warnings():
    warnings.simplefilter("error", UserWarning)
    try:
        with t.assertWarns(FutureWarning):
            warnings.warn("bad")
    except UserWarning:
        print("preserved")
with t._assertNotWarns(FutureWarning):
    pass
try:
    with t._assertNotWarns(FutureWarning):
        warnings.warn("later", FutureWarning)
except AssertionError as exc:
    print(exc)
