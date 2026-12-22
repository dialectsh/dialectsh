# SPDX-License-Identifier: MIT
import unittest

class Legacy:
    addDuration = unittest.TestResult.addDuration

print(Legacy().addDuration("case", 0.1))
