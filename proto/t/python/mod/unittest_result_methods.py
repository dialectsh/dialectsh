# SPDX-License-Identifier: MIT
import unittest
r = unittest.TestResult()
case = unittest.TestCase()
r.addSkip(case, 'reason')
r.addUnexpectedSuccess(case)
print(r.skipped[0][1], len(r.unexpectedSuccesses))
