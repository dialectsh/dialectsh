# SPDX-License-Identifier: MIT
from unittest.mock import patch, DEFAULT

class Service:
    on = True
    fn = None

with patch.multiple(Service, on=False, fn=DEFAULT) as changed:
    print(Service.on, changed['fn'] is Service.fn)
try:
    with patch.multiple(Service, on=False, missing=1):
        pass
except AttributeError:
    print(Service.on, Service.fn)

@patch.multiple(Service, fn=DEFAULT, token=DEFAULT, create=True)
def run(fn, token):
    print(fn is Service.fn, token is Service.token)

run()
print(hasattr(Service, 'token'))
