# SPDX-License-Identifier: MIT
import unittest as u

class Case(u.TestCase):
    def runTest(self):
        pass

for cls in (u.TestSuite, u.BaseTestSuite):
    suite = cls([cls([Case(), Case()])])
    suite.run(u.TestResult())
    print(list(suite), suite.countTestCases())
    keep = cls([Case()])
    keep._cleanup = []
    keep.run(u.TestResult())
    print(isinstance(list(keep)[0], Case))
