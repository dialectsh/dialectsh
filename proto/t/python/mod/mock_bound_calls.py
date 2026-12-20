# SPDX-License-Identifier: MIT
from unittest.mock import Mock, call, create_autospec

def emit(x, y=2, *, flush=False):
    pass

for m in (Mock(spec=emit), create_autospec(emit)):
    m(1, y=4, flush=True)
    m.assert_called_with(y=4, x=1, flush=True)
    m.assert_any_call(1, 4, flush=True)
    m.assert_has_calls([call(x=1, y=4, flush=True)])
    print(m.call_args)
