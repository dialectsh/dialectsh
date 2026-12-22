# SPDX-License-Identifier: MIT
import unittest

class Group(unittest.TestSuite):
    def __call__(self, result):
        print("called", result._testRunEntered)
        return super().__call__(result)

r = unittest.TestResult()
unittest.TestSuite([Group()])(r)
print(r._testRunEntered)
