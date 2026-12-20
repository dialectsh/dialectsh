# SPDX-License-Identifier: MIT
import csv

class D(csv.excel):
    delimiter = '::'

try:
    D()
except csv.Error as exc:
    print(exc)
D.delimiter = ':'
print(D().delimiter)
