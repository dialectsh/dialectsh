# SPDX-License-Identifier: MIT
import io
import unittest

stream = io.StringIO()
runner = unittest.TextTestRunner(stream=stream)
print(unittest.runner.TextTestRunner is type(runner))
runner.stream.write("start")
runner.stream.writeln("")
runner.stream.writeln("end")
print(repr(runner.stream.getvalue()))

class Output(io.StringIO):
    def flush(self):
        self.flushed = True

class Case(unittest.TestCase):
    def runTest(self):
        self.fail()
    def tearDown(self):
        self.fail()

out = Output()
Case().run(unittest.TextTestResult(unittest.runner._WritelnDecorator(out), True, 2))
print(out.flushed, out.getvalue().count('runTest ('))
