# SPDX-License-Identifier: MIT
import sys
impl = sys.implementation
print(impl.version == sys.version_info)
print(impl.name in repr(impl), "version=" in repr(impl))
