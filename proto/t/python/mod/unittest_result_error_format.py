# SPDX-License-Identifier: MIT
import unittest
from unittest.result import TestResult

class Report(TestResult):
    def _exc_info_to_string(self, info, test):
        return "custom"

r = Report()
r.failfast = True
r.addError(None, None)
print(isinstance(r, unittest.TestResult), r.errors, r.shouldStop)
