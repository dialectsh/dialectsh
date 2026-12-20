# SPDX-License-Identifier: MIT
import unittest, asyncio
events = []
class CM:
    async def __aenter__(self):
        events.append("enter")
        return 2
    async def __aexit__(self, *exc):
        events.append("exit")
async def cleanup(x):
    events.append(x)
class Case(unittest.IsolatedAsyncioTestCase):
    async def asyncSetUp(self):
        self.loop = asyncio.get_running_loop()
        self.addAsyncCleanup(cleanup, "done")
    async def runTest(self):
        events.append(await self.enterAsyncContext(CM()))
    async def asyncTearDown(self):
        events.append(self.loop is asyncio.get_running_loop())
r = Case().run()
print(r.wasSuccessful(), events)
if not r.wasSuccessful():
    print(r.errors)
