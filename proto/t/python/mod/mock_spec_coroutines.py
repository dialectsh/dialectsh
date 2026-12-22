# SPDX-License-Identifier: MIT
from unittest.mock import Mock, AsyncMock, MagicMock
class API:
    async def read(self):
        pass
    def close(self):
        pass
    @property
    def guard(self):
        raise AssertionError
client = Mock(spec=API())
print(isinstance(client.read, AsyncMock), isinstance(client.close, AsyncMock))
print(isinstance(AsyncMock(spec=API).close, MagicMock))
