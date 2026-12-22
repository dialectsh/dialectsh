# SPDX-License-Identifier: MIT
# Tasks run in a copy of the creating context (or the one given); asynchronous tests share one context.
import asyncio, contextvars
V = contextvars.ContextVar('V', default='unset')
async def child(): return V.get()
async def setter(): V.set('in-task'); return V.get()
async def main():
    V.set('outer')
    print(await asyncio.create_task(child()))
    print(await asyncio.create_task(setter()), V.get())
    ctx = contextvars.copy_context()
    await asyncio.create_task(setter(), context=ctx)
    print(ctx[V], V.get())
    print(await asyncio.gather(child(), child()))
V.set('before-run')
asyncio.run(main())
print(V.get())
import unittest
class T(unittest.IsolatedAsyncioTestCase):
    def setUp(self): V.set('setUp')
    async def asyncSetUp(self): V.set(V.get()+'+async')
    async def test_x(self): self.assertEqual(V.get(), 'setUp+async')
    def tearDown(self): self.assertEqual(V.get(), 'setUp+async')
r = T('test_x').run(); print(r.errors, r.failures, V.get())
