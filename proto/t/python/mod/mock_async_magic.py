# SPDX-License-Identifier: MIT
import asyncio
import inspect
from unittest.mock import AsyncMock, MagicMock

async def main():
    for cls in (AsyncMock, MagicMock):
        m = cls()
        m.__aenter__.return_value = 4
        m.__aiter__.return_value = [1, 2]
        async with m as value:
            print(value, [x async for x in m])
        print(inspect.iscoroutinefunction(m.__anext__), m.__aexit__.await_count)
    action = AsyncMock(side_effect=[3])
    print(await action())
    try:
        await action()
    except StopAsyncIteration:
        print("done")

asyncio.run(main())
