# SPDX-License-Identifier: MIT
from unittest.mock import Mock, patch

m = Mock()
first = m.alpha
m.mock_add_spec(["beta"])
print("beta" in dir(m), hasattr(m, "alpha"))
m.mock_add_spec(["alpha"])
print(first is m.alpha)
m.reset_mock()
print(sorted(m._mock_children))
with patch("unittest.mock.FILTER_DIR", False):
    print("_mock_name" in dir(m))
