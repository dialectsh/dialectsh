# SPDX-License-Identifier: MIT
import unittest

class Case(unittest.TestCase):
    def runTest(self):
        with self.subTest(a=1, b=2):
            parent = self._subtest
            with self.subTest(b=3):
                print(self._subtest.id().split(' ')[-2:])
            print(self._subtest is parent)
        print(self._subtest is None)

print(Case().run().wasSuccessful())
