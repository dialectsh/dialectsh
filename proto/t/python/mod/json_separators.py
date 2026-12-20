# SPDX-License-Identifier: MIT
import json
try:
    json.dumps([1, 2], separators=(None, ':'))
except TypeError:
    print('invalid separator')
