# SPDX-License-Identifier: MIT
import sys
print(sys.stdout.__class__.__module__, IOError is OSError, EnvironmentError is OSError)
print(sys.intern("name") is sys.intern("na" + "me"))
