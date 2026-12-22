# SPDX-License-Identifier: MIT
import sys, subprocess

args = [sys.executable, "-m", "json.tool", "--sort-keys", "--compact", "--json-lines"]
print(subprocess.check_output(args, input=b'{"b": 1, "a": 2}\n[3, 4]\n'))
