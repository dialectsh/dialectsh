# SPDX-License-Identifier: MIT
from unittest.mock import Mock, create_autospec

m = Mock()
for key in ("assret_called", "called_once", "asert_count"):
    try:
        getattr(m, key)
    except AttributeError:
        print(key)
print(callable(Mock(spec=["called_once"]).called_once))
try:
    create_autospec(object, auto_spec=True)
except RuntimeError:
    print("invalid keyword")
