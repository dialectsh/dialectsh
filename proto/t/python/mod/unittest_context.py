# SPDX-License-Identifier: MIT
import unittest
from contextlib import nullcontext

events = []
class Case(unittest.IsolatedAsyncioTestCase):
    @classmethod
    def setUpClass(cls):
        cls.addClassCleanup(events.append, cls.enterClassContext(nullcontext(4)))

    async def asyncSetUp(self):
        events.append(1)

    async def test_order(self):
        self.addCleanup(events.append, self.enterContext(nullcontext(3)))
        events.append(2)

result = unittest.TestSuite([Case("test_order")]).run(unittest.TestResult())
print(result.wasSuccessful(), events)
