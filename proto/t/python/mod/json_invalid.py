# SPDX-License-Identifier: MIT
import json

for value in (None, {}, memoryview(b"42")):
    try:
        json.loads(value)
    except TypeError as exc:
        print(exc)
