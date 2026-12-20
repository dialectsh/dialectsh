# SPDX-License-Identifier: MIT
import os, subprocess as s
os.environ.pop("R3_TEST", None)
os.putenv('R3_TEST','abc')
try: del os.environ['R3_TEST']
except KeyError: pass
print(s.run(['printenv','R3_TEST'],capture_output=True).stdout)
