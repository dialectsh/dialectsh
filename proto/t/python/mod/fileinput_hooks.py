# SPDX-License-Identifier: MIT
import fileinput, builtins
with fileinput.FileInput(["first", "second"]) as f:
    print(f._files)
print(f._files)
old = builtins.open
try:
    builtins.open = lambda *a, **k: (a, k)
    print(fileinput.hook_compressed("a.txt", "r"))
    print(fileinput.hook_encoded("ascii")("a.txt", "r"))
finally:
    builtins.open = old
