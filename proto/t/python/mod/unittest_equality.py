# SPDX-License-Identifier: MIT
import unittest as u
class Case(u.TestCase):
    def test_one(self): pass
    def test_two(self): pass
a, b = Case("test_one"), Case("test_one")
print(a == b, len({a, b}), a == Case("test_two"))
print(u.TestSuite([a]) == u.TestSuite([b]))
print(u.FunctionTestCase(int) == u.FunctionTestCase(str))
