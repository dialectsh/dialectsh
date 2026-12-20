# SPDX-License-Identifier: MIT
import unittest

class Runner:
    def __init__(self, **options):
        print(options["verbosity"], options["buffer"], options["tb_locals"])

    def run(self, test):
        return test

class Program(unittest.TestProgram):
    def createTests(self):
        print(self.testNamePatterns, self.testNames)
        self.test = "suite"

p = Program(argv=["demo", "-b", "-v", "--locals", "-k", "word", "Sample"], testRunner=Runner, exit=[])
print(p.result, p.failfast, p.catchbreak)
