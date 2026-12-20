# SPDX-License-Identifier: MIT
import os.path as p
import os, posixpath
print(p is posixpath, p.join("a","/b",""), p.split("//x/"), p.splitext(".env"))
print(p.normpath("//a/../b"), p.relpath("/a/b","/a/c"), p.join(b"a", b"b"))
print(p.commonpath(["/a/b", "/a/ba"]), p.commonprefix(["hi","hill"]))
os.environ["HOME"] = "/test"
print(p.expanduser("~/src"), p.expandvars("$HOME/${HOME}"))
print(p.samefile(".", p.realpath(".")), p.isdir(p.abspath(".")), p.isfile(__file__))
