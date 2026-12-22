# SPDX-License-Identifier: MIT
from unittest.mock import mock_open

opener = mock_open(read_data=b'one\ntwo\n')
f = opener('a')
print(next(f), list(f))
print(opener('b').read(3))
f.readline.return_value = b'fixed'
print(f.readline())
with opener('c') as handle:
    print(handle.read())
print(handle.close.call_count)
