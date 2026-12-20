# SPDX-License-Identifier: MIT
import inspect
async def gen():
    yield 1
print(inspect.iscode(gen.__code__), inspect.isframe(inspect.currentframe()))
print(inspect.isasyncgen(gen()), inspect.iscoroutine(gen()))
try:
    raise ValueError()
except ValueError as e:
    print(inspect.istraceback(e.__traceback__))
    print(inspect.trace()[-1].function)
print(inspect.getattr_static(3, "missing", None))
class Wait:
    def __await__(self):
        yield
print(inspect.isawaitable(Wait()), inspect.isawaitable(Wait))
