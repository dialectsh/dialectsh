# SPDX-License-Identifier: MIT
from unittest.mock import Mock, create_autospec, seal

class Factory(Mock):
    def _get_child_mock(self, **kw):
        return Mock(**kw)

m = Factory(name="service")
print(isinstance(m.fetch, Factory), m.fetch._extract_mock_name())
m.side_effect = [2, 4]
print(next(m.side_effect), m())

class Record:
    field = 1

r = create_autospec(Record)
seal(r)
print(callable(r.field))
