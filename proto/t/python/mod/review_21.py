# SPDX-License-Identifier: MIT
import subprocess as s
try: s.run(['/bin/true'],stdout=s.STDOUT)
except Exception as e: print(type(e).__name__)
