# SPDX-License-Identifier: MIT
from unittest.mock import Mock, seal, DEFAULT

m = Mock(name='api')
m.child.ready = True
seal(m)
m.child.ready = False
print(m.child.ready)
for f in (lambda: m.child(), lambda: setattr(m.child, 'x', 1), lambda: m.extra):
    try:
        f()
    except AttributeError as exc:
        print(exc)
w = Mock(wraps='green')
print(w.upper.return_value is DEFAULT, w.upper())
try:
    w.unknown
except AttributeError:
    print('missing')
