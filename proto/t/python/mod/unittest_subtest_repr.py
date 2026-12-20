# SPDX-License-Identifier: MIT
import unittest
class Opaque:
    def __repr__(self):
        raise ValueError()
class Test(unittest.TestCase):
    def runTest(self):
        with self.subTest(value=Opaque()):
            pass
print(Test().run().wasSuccessful())
