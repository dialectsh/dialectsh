# SPDX-License-Identifier: MIT
class Record:
    pass
for v in [Record(), 1, None]:
    try:
        x, y = v
    except TypeError as exc:
        print(exc)
