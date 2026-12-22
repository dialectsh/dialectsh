# SPDX-License-Identifier: MIT
from unittest.mock import AsyncMock, call
async def read(x):
    pass
m = AsyncMock(spec=read)
try:
    m.assert_has_awaits([call(2)])
except AssertionError as exc:
    print(exc)
