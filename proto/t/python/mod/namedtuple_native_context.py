# SPDX-License-Identifier: MIT
from unittest.mock import AsyncMock
async def task():
    return 'done'
coro = AsyncMock(side_effect=task)()
try:
    coro.send(None)
except StopIteration as exc:
    print(exc.value)
