# SPDX-License-Identifier: MIT
import tarfile as tar

for n in (31, 2**30, -1, -257, 2**72):
    raw = tar.itn(n, 12, tar.GNU_FORMAT)
    print(raw.hex(), tar.nti(raw))
print(tar.nti(b"  \0"))
try:
    tar.nti(b"9")
except tar.InvalidHeaderError:
    print("invalid")
try:
    tar.itn(-1)
except ValueError:
    print("overflow")
