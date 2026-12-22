# SPDX-License-Identifier: MIT
import unittest, warnings, io

def run(result):
    result.testsRun += 1
stream = io.StringIO()
result = unittest.TextTestRunner(stream).run(run)
print(result.testsRun, stream.getvalue().splitlines()[-1])

class Legacy:
    def startTest(self, test):
        pass
    def stopTest(self, test):
        pass
    def addSuccess(self, test):
        print('success')

class Case(unittest.TestCase):
    def runTest(self):
        self.skipTest('reason')

with warnings.catch_warnings(record=True) as seen:
    warnings.simplefilter('always')
    Case().run(Legacy())
    print(seen[0].category.__name__)
