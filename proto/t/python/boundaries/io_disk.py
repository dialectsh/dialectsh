# SPDX-License-Identifier: MIT
import sys
path = sys.argv[1]
with open(path, "x+", newline="\r\n") as f:
    f.writelines(["é\n", "a\n"])
    f.flush()
    print(f.tell(), f.seek(0), repr(f.read(2)), f.tell())
try:
    open(path, "x")
except FileExistsError as e:
    print(e.errno, e.filename == path)
with open(path, "a+b") as f:
    f.seek(0)
    f.write(b"\xff")
    f.flush()
    print(f.tell())
with open(path, errors="replace") as f:
    print(f.readlines())
with open(path) as f:
    try:
        f.read()
    except UnicodeDecodeError:
        print("strict")
with open(path, "r+b") as f:
    print(f.read(2), f.truncate(4), f.tell())
    f.write(b"ok")
with open(path,"rb") as f:
    print(f.read())
