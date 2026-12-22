# SPDX-License-Identifier: MIT
import unittest

class Case(unittest.TestCase):
    def runTest(self):
        """
        First line
        second
        """

def options(stream, descriptions, verbosity):
    return descriptions, verbosity

print(Case().shortDescription())
runner = unittest.TextTestRunner(descriptions="labels", verbosity="debug", resultclass=options)
print(runner._makeResult())
