# SPDX-License-Identifier: MIT
import unittest
from contextlib import nullcontext
def setUpModule():
    value = unittest.enterModuleContext(nullcontext(42))
    unittest.addModuleCleanup(print, value, end="!\n")
def tearDownModule():
    print("teardown")
class Case(unittest.TestCase):
    def runTest(self):
        self.addCleanup(print, "done")
print(unittest.TestSuite([Case()]).run(unittest.TestResult()).wasSuccessful())
