# SPDX-License-Identifier: MIT
import sys, subprocess, os

print(os.path.isabs(sys.executable))
print(subprocess.check_output([sys.executable, "-c", "print(2**12)"], text=True).strip())
