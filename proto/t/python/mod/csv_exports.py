# SPDX-License-Identifier: MIT
import csv
print(len(csv.__all__), all(hasattr(csv, name) for name in csv.__all__))
