# SPDX-License-Identifier: MIT
import os, tempfile, unittest
with tempfile.TemporaryDirectory() as folder:
    with open(os.path.join(folder, "test_broken.py"), "w") as f:
        f.write("raise ImportError('broken')\n")
    loader = unittest.TestLoader()
    result = loader.discover(folder).run(unittest.TestResult())
    print(result.testsRun, len(result.errors), len(loader.errors))
class Result(unittest.TestResult):
    def addSuccess(self, test):
        print("passed", self.testsRun)
class Basic(unittest.TestCase):
    def runTest(self):
        pass
Basic().run(Result())
