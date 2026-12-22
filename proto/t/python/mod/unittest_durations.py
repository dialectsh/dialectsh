# SPDX-License-Identifier: MIT
import io
import unittest

class Case(unittest.TestCase):
    def runTest(self):
        pass

stream = io.StringIO()
result = unittest.TextTestRunner(stream, durations=1, verbosity=2).run(Case())
print(result.durations, len(result.collectedDurations))
print("Slowest test durations" in stream.getvalue())
print(unittest.removeResult(result), unittest.removeResult(result))
