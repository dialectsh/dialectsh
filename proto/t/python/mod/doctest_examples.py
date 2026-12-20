# SPDX-License-Identifier: MIT
"""
>>> x = 20
>>> x + 2
22
"""
import doctest
print(doctest.DocTestSuite().countTestCases())
r = doctest.testmod()
print(r.failed, r.attempted)
