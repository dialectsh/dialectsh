# SPDX-License-Identifier: MIT
import inspect, os, sys
for fn in (os.get_inheritable, os.set_inheritable, os.lseek, os.fstat, sys.getfilesystemencoding):
    print(inspect.signature(fn))
