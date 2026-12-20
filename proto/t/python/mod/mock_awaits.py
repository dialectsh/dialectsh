# SPDX-License-Identifier: MIT
import asyncio
from unittest.mock import AsyncMock, call, ANY

async def main():
    m = AsyncMock(return_value=None)
    first = m(1)
    await m(2)
    await first
    m.assert_has_awaits([call(2), call(1)])
    m.assert_awaited_with(ANY)
    m.assert_has_awaits([call(1), call(2)], any_order=[True])
    try:
        m.assert_has_awaits([call(1)] * 2, any_order=True)
    except AssertionError:
        print(m.await_args_list)

asyncio.run(main())
