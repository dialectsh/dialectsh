# SPDX-License-Identifier: MIT
import platform
import sys

print(platform.python_implementation().lower() == sys.implementation.name)
print(platform.python_version() == sys.version.split()[0])
