# SPDX-License-Identifier: MIT
import unittest
class Result(unittest.TestResult):
    def startTestRun(self): print("start")
    def stopTestRun(self): print("end")
class Case(unittest.TestCase):
    def defaultTestResult(self): return Result()
    def runTest(self): print("body")
Case().run()
Case().run(Result())
