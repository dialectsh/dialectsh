# SPDX-License-Identifier: MIT
import unittest, sys, io, re

events = []
class TestLifecycle(unittest.TestCase):
    def setUp(self):
        self.addCleanup(events.append, "first")
        self.addCleanup(events.append, "second")
    def tearDown(self):
        events.append("down")
    def test_selected(self):
        events.append("selected")
    @unittest.skipUnless([], "empty")
    def test_skipped(self):
        self.fail()
    @unittest.skip("ignored")
    def test_other(self):
        self.fail()

mod = sys.modules[__name__]
loader = unittest.TestLoader()
print(loader.getTestCaseNames(TestLifecycle))
print(loader.loadTestsFromModule(mod).countTestCases())
print(loader.loadTestsFromName("TestLifecycle.test_selected", mod).countTestCases())
stream = io.StringIO()
old = sys.stderr
sys.stderr = stream
try:
    program = unittest.main(argv=["demo", "-v", "-k", "select", "TestLifecycle"], exit=[])
finally:
    sys.stderr = old
print(program.result.testsRun, events)
print(re.sub(r"in [0-9.]+s", "in Xs", stream.getvalue()).rstrip())
