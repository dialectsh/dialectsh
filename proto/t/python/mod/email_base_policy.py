# SPDX-License-Identifier: MIT
from email._policybase import compat32, Compat32
from email import policy
print(isinstance(compat32, Compat32), compat32 is policy.compat32)
