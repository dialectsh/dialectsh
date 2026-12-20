# SPDX-License-Identifier: MIT
import re

for flag in (re.I, re.I | 1024, re.S | 65536):
    print(repr(~flag))
