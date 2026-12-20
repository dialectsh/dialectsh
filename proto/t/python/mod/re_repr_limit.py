# SPDX-License-Identifier: MIT
import re

for pattern in ("é" * 250, b"x" * 250):
    text = repr(re.compile(pattern, re.I))
    print(len(text), text[-18:])
