# SPDX-License-Identifier: MIT
from unittest.mock import Mock, MagicMock

root = Mock()
root.save = Mock(return_value=None)
root.save(1)
other = MagicMock(name="worker")
root.attach_mock(other, "load")
other(2)
root.return_value = Mock()
root().close()
print(root.method_calls, root.mock_calls)
root.reset_mock()
print(other.called, root.save.called)
root.configure_mock(**{"file.read.return_value": 7, "file": Mock()})
print(root.file.read())
root.loop = root
root.reset_mock()

from unittest.mock import create_autospec
root.add = create_autospec(lambda x: x)
root.add(4)
print(root.add.mock.called, root.mock_calls)
