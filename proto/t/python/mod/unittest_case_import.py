# SPDX-License-Identifier: MIT
from unittest.case import TestCase, _Outcome
from unittest import TestCase as PublicCase
print(TestCase is PublicCase, _Outcome().success)
