# SPDX-License-Identifier: MIT
import abc
import types
import unittest

class Base(unittest.TestCase, metaclass=abc.ABCMeta):
    @abc.abstractmethod
    def test_a(self): pass

class Case(Base):
    def test_a(self): pass
    def test_b(self): pass
    @staticmethod
    def factory():
        return Case("test_b")

mod = types.ModuleType("example")
mod.Base, mod.Case = Base, Case
mod.FunctionTestCase = unittest.FunctionTestCase
loader = unittest.TestLoader()
loader.sortTestMethodsUsing = lambda x, y: (x < y) - (x > y)
print(loader.getTestCaseNames(Case))
print(loader.loadTestsFromModule(mod).countTestCases())
print(list(loader.loadTestsFromName("Case.factory", mod))[0]._testMethodName)
try:
    loader.loadTestsFromTestCase(unittest.TestSuite)
except TypeError:
    print("invalid case")
