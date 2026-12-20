# SPDX-License-Identifier: MIT
"""
>>> print("sample")
sam...
>>> raise ValueError("oops")
Traceback (most recent call last):
ValueError: oops

"""
import doctest, unittest
def load_tests(loader, tests, pattern):
    tests.addTest(doctest.DocTestSuite(optionflags=doctest.ELLIPSIS))
    tests.addTest(doctest.DocFileSuite(__file__, module_relative=False, optionflags=doctest.ELLIPSIS))
    return tests
suite = load_tests(None, unittest.TestSuite(), None)
r = unittest.TestResult()
suite.run(r)
print(r.testsRun, r.wasSuccessful())
