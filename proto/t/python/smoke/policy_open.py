# SPDX-License-Identifier: MIT
# The mode a policy is told by os.open is that of its flags, and by open() that of its mode. f, fr, fw
# and fa are there.
import os
def call(what, name, *rest):
    try:
        fd = os.open(name, *rest)
        os.close(fd)
        print(what, "done")
    except PermissionError as e:
        print(what, e)
R, W, RW, C, T, A, X = (os.O_RDONLY, os.O_WRONLY, os.O_RDWR, os.O_CREAT, os.O_TRUNC, os.O_APPEND, os.O_EXCL)
call("read", "f", R)
call("read nofollow", "f", R | os.O_NOFOLLOW)
call("read append", "f", R | A)
call("read create", "f", R | C)
call("write", "f", W)
call("write create", "f", W | C | T)
call("append", "f", W | A)
call("append create", "f", W | C | A)
call("append truncate", "f", W | A | T)
call("both", "f", RW)
call("both append", "f", RW | A)
call("read truncate", "f", R | T)
call("new", "fn", W | C | X)
os.remove("fn")
call("new both", "fn", RW | C | X)
os.remove("fn")
call("new read", "fn", R | C | X)
for mode in ("rb", "wb", "ab", "r+b", "w+b", "a+b"):
    open("f", mode).close()
# a rule on reads, and one on writes, which sees every open that changes the file
call("denied read", "fr", R)
call("allowed write", "fr", W)
call("allowed read", "fw", R)
for flags in (W, W | A, RW, R | C, R | T):
    call("denied write", "fw", flags)
print(os.path.getsize("fw"))
# a file that may only be appended to: cutting or extending it is a write of its own
def cut(what, open_it, size):
    try:
        f = open_it()
        f.write(b"+")
        f.flush()
        f.truncate(size)
        print(what, "done")
    except PermissionError as e:
        print(what, e.strerror)
call("append only", "fa", W | A)
call("append only, emptied", "fa", W | A | T)
cut("cut", lambda: open("fa", "ab"), 0)
cut("extended", lambda: open("fa", "ab"), 100)
cut("cut a descriptor", lambda: os.fdopen(os.open("fa", W | A), "ab"), 0)
try:
    os.truncate("fa", 0)
except PermissionError as e:
    print("os.truncate", e.strerror)
print(open("fa").read())
