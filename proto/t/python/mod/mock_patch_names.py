# SPDX-License-Identifier: MIT
from unittest.mock import patch
class Reader:
    def get(self):
        pass
with patch.object(Reader, 'get') as mock:
    print(mock._mock_name)
with patch.object(Reader, 'get', name='read') as mock:
    print(mock._mock_name)
