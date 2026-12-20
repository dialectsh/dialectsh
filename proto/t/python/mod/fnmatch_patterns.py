# SPDX-License-Identifier: MIT
import fnmatch as f
for pattern in ["*.py", "a?b*", "[!a-z]*", "*a*b*c", "[[]", "a-b"]:
    print(f.translate(pattern), f.filter(["abc", "A.py", "a/b", "[", "a-b"], pattern))
print(f.fnmatch("x/y", "*"), f.fnmatchcase("ABC", "a*"), f.fnmatch(b"abc", b"?bc"))
