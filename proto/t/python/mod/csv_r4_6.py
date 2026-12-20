# SPDX-License-Identifier: MIT
import csv
print(list(csv.reader(['"a\\\n"\n', 'b\n'], escapechar="\\")))
