# SPDX-License-Identifier: MIT
import csv

print(list(csv.reader(["a,b\\\n", "\n"], escapechar="\\")))
print(list(csv.reader(['"line\n', '"\n'])))
