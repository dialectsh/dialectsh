# SPDX-License-Identifier: MIT
import asyncio
from unittest.mock import AsyncMock, sentinel, seal, Mock, PropertyMock, mock_open
m = AsyncMock(return_value=4)
print(asyncio.run(m(2)), m.await_count)
m.assert_awaited_once_with(2)
class A:
    x = PropertyMock(return_value=sentinel.x)
print(A().x is sentinel.x)
o = Mock()
seal(o)
print(hasattr(o, "missing"))
print(mock_open(read_data="abc")().read(2))
