# SPDX-License-Identifier: MIT
from unittest.mock import patch, create_autospec
import inspect

class Data:
    def read(self, n):
        pass

    @classmethod
    def from_text(cls, s):
        pass

loader = create_autospec(Data.__dict__["from_text"])
print(inspect.signature(loader))
obj = Data()
with patch.object(Data, "read", autospec=True) as read:
    obj.read(4)
    print(read.call_args.args == (obj, 4))
    obj.read.assert_called_once_with(obj, 4)
