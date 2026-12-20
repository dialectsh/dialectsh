# SPDX-License-Identifier: MIT
import types
import unittest

loader = unittest.loader.TestLoader()
mod = types.ModuleType("example")
def broken(loader, tests, pattern):
    raise ValueError("hook")

mod.load_tests = broken
for suite in (loader.loadTestsFromName("missing", mod),
              loader.loadTestsFromName("absent_example_module"),
              loader.loadTestsFromModule(mod)):
    result = unittest.TestResult()
    suite.run(result)
    print(result.testsRun, len(result.errors))
print(len(loader.errors))
