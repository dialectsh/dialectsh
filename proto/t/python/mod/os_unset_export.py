# SPDX-License-Identifier: MIT
import os, subprocess
key = 'DSH_TEMP_EXPORT'
os.environ.pop(key, None)
os.putenv(key, 'value')
try:
    del os.environ[key]
except KeyError:
    print('missing')
print(subprocess.run(['printenv', key], capture_output=True).returncode)
