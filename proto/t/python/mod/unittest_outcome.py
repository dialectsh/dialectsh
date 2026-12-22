# SPDX-License-Identifier: MIT
import unittest
from unittest.case import _Outcome

test = unittest.TestCase()
result = unittest.TestResult()
test._outcome = state = _Outcome(result)
test.addCleanup(lambda: 1 / 0)
print(test.doCleanups(), state.success, len(result.errors))
