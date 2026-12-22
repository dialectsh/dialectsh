# SPDX-License-Identifier: MIT
import sys, subprocess

args = [sys.executable, "-m", "gzip"]
data = subprocess.check_output(args + ["--fast"], input=b"ab\x00cd")
print(data[:2], subprocess.check_output(args + ["-d"], input=data))
