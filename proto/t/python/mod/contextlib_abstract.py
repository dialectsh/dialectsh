# SPDX-License-Identifier: MIT
from contextlib import AbstractContextManager, AbstractAsyncContextManager, closing

class Manager(AbstractContextManager[int]):
    def __exit__(self, *exc):
        return super().__exit__(*exc)

for cls in (AbstractContextManager, AbstractAsyncContextManager):
    try:
        cls()
    except TypeError:
        print("abstract")
with Manager() as obj:
    print(isinstance(obj, Manager), issubclass(closing, AbstractContextManager))

class Async(AbstractAsyncContextManager):
    async def __aexit__(self, *exc):
        return await super().__aexit__(*exc)

async def check():
    async with Async() as value:
        print(isinstance(value, Async))
try:
    check().send(None)
except StopIteration:
    pass
