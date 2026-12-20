# SPDX-License-Identifier: MIT
import string
try:
    string.Formatter().format()
except TypeError:
    print('missing')
