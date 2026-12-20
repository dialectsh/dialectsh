# SPDX-License-Identifier: MIT
import json
try:
    json.loads('['*100000+']'*100000)
except RecursionError:
    print("deep")
