# SPDX-License-Identifier: MIT
import unittest

class Report(unittest.TestResult):
    def addSubTest(self, test, subtest, err):
        print('outcome', err[0].__name__ if err else 'ok')
        super().addSubTest(test, subtest, err)

class Case(unittest.TestCase):
    def runTest(self):
        for i in [1, 0, 2]:
            with self.subTest(i=i):
                self.assertTrue(i)
    def tearDown(self):
        print('cleanup')

for flag in (False, True):
    result = Report()
    result.failfast = flag
    Case().run(result)
    print(len(result.failures), result.shouldStop)
