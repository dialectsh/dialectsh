# SPDX-License-Identifier: MIT
from unittest.mock import Mock, InvalidSpecError, patch, create_autospec, seal

class Service:
    def load(self):
        pass

with patch.object(Service, "load") as replacement:
    try:
        Mock(spec=replacement)
    except InvalidSpecError:
        print("mock spec")
    try:
        create_autospec(Service).load
    except InvalidSpecError:
        print("patched spec")

obj = create_autospec(Service)
seal(obj)
try:
    obj.load().extra
except AttributeError:
    print("sealed")
