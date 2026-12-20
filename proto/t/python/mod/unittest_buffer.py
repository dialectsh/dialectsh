# SPDX-License-Identifier: MIT
import contextlib
import io
import unittest

class Example(unittest.TestCase):
    def runTest(self):
        print("discard")
    def test_bad(self):
        print("keep", end="")
        self.fail()

class Broken(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        print("setup")
        raise ValueError

out = io.StringIO()
with contextlib.redirect_stdout(out):
    suite = unittest.TestSuite([Example(), Example("test_bad"), Broken()])
    result = unittest.TextTestRunner(stream=io.StringIO(), buffer=[1]).run(suite)
print(repr(out.getvalue()))
print("Stdout:\nkeep" in result.failures[0][1])
print(result.errors[0][0].description)
