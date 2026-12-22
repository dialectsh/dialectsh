# SPDX-License-Identifier: MIT
import io, unittest

class Result(unittest.TestResult):
    def startTestRun(self):
        print('start', self.failfast, self.buffer, self.tb_locals)

    def stopTestRun(self):
        print('stop')

stream = io.StringIO()
runner = unittest.TextTestRunner(stream, failfast=True, buffer=True, tb_locals=True)
runner._makeResult = Result
runner.run(unittest.TestSuite())
print(stream.getvalue().splitlines()[-1])
try:
    runner.run(lambda result: 1 / 0)
except ZeroDivisionError:
    print('caught')
