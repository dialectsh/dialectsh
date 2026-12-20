# SPDX-License-Identifier: MIT
import unittest
def work():
    print("work")
t = unittest.FunctionTestCase(work, description="checks")
print(t.id(), t.shortDescription())
print(unittest.BaseTestSuite([t]).run(unittest.TestResult()).wasSuccessful())
class A(unittest.IsolatedAsyncioTestCase):
    async def test_run(self):
        print("async")
A("test_run").debug()
