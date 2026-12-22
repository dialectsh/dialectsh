# SPDX-License-Identifier: MIT
from unittest.mock import Mock, create_autospec
import unittest

class Device:
    state = None
    def assert_ready(self):
        pass

for spec in (Device, Device()):
    m = Mock(spec_set=spec)
    m.state = 1
    m.assert_ready()
    print(isinstance(m, Device), m.state, m.assert_ready.called, "spec_set='Device'" in repr(m))
    try:
        m.extra = True
    except AttributeError:
        print("strict")

m = Mock()
m.__class__ = Device
print(isinstance(m, Device))
print(create_autospec(lambda: 0, spec_set=True).__name__)

class Callback:
    __name__ = 42
    def __call__(self):
        pass

try:
    unittest.TestCase().assertRaises(ValueError, Callback())
except AssertionError:
    print("assertion failed")
