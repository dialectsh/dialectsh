# SPDX-License-Identifier: MIT
import unittest

t = unittest.TestCase()
t.addCleanup(print, "done")
t.addCleanup(lambda: 1 / 0)
print(t.doCleanups())

class Case(unittest.TestCase):
    def runTest(self):
        pass

for fail in (False, True):
    if fail:
        Case.addClassCleanup(lambda: 1 / 0)
    try:
        unittest.TestSuite([Case()]).debug()
    except ZeroDivisionError:
        print("cleanup")
