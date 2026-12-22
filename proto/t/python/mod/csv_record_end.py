# SPDX-License-Identifier: MIT
import csv
print(next(csv.reader(['"yes"\\'], escapechar='\\')))
try:
    next(csv.reader(['first\rsecond']))
except csv.Error as exc:
    print(exc)
