# SPDX-License-Identifier: MIT
import asyncio
import inspect
from unittest.mock import patch, AsyncMock

async def fetch(key):
    return key

original = fetch

@patch("__main__.fetch")
async def run(mock):
    mock.return_value = "mocked"
    print(isinstance(mock, AsyncMock), await fetch(3))

print(inspect.iscoroutinefunction(run))
asyncio.run(run())
print(fetch is original)
with patch("__main__.fetch", autospec=True, return_value=8) as f:
    try:
        pending = f()
        print(f.call_count)
        asyncio.run(pending)
    except TypeError:
        print("bad signature")
    print(asyncio.run(fetch(4)))
print(fetch is original)
