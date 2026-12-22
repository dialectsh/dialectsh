# SPDX-License-Identifier: MIT
import difflib as d
for fn, args in [(d.unified_diff, ([b'left'], ['right'])),
                 (d.context_diff, (['left'], [], b'name')),
                 (d.diff_bytes, (d.context_diff, [], ['right']))]:
    try:
        list(fn(*args))
    except TypeError as exc:
        print(exc)
