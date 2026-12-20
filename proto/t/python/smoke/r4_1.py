# SPDX-License-Identifier: MIT
import fileinput
with open("n","w") as f: f.write("original")
with fileinput.input("n", inplace=True) as lines:
    try: lines.readline(10)
    except TypeError: pass
print(repr(open("n").read()))
