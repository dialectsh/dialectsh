# SPDX-License-Identifier: MIT
for op in (abs, lambda x: -x, lambda x: +x, lambda x: ~x):
    try:
        op({})
    except TypeError as exc:
        print(exc)
