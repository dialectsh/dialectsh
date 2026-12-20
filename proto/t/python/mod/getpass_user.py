# SPDX-License-Identifier: MIT
import os, getpass
os.environ['LOGNAME'] = 'sample'
print(getpass.getuser(), issubclass(getpass.GetPassWarning, UserWarning))
