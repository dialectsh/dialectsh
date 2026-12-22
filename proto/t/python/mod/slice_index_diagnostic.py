# SPDX-License-Identifier: MIT
for seq in (b'ab', [0], range(5)):
    try:
        seq[:1.5]
    except TypeError as exc:
        print(exc)
