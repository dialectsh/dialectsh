# SPDX-License-Identifier: MIT
from unittest.mock import Mock, create_autospec

other = Mock()
parent = create_autospec(lambda: None, return_value=other)
parent()(5)
print(parent.mock_calls, other.mock_calls)
parent.reset_mock()
print(other.call_count)
