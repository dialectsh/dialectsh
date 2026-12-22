# SPDX-License-Identifier: MIT
from unittest.mock import AsyncMock
async def plus(n):
    return n + 1
async def use():
    effect = AsyncMock(side_effect=plus)
    wrapped = AsyncMock(wraps=effect)
    return await wrapped(8), effect.await_count
try:
    use().send(None)
except StopIteration as done:
    print(done.value)
