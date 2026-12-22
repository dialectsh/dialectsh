# SPDX-License-Identifier: MIT
import unittest
import warnings

class Case(unittest.TestCase):
    def runTest(self):
        return False

with warnings.catch_warnings(record=True) as seen:
    warnings.simplefilter("always")
    print(Case().run().wasSuccessful())
    print(seen[0].category.__name__, "runTest" in str(seen[0].message))
