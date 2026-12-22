# SPDX-License-Identifier: MIT
import tarfile

for width in (2, 6):
    raw = tarfile.stn("éx", width, "utf8", "strict")
    print(raw, tarfile.nts(raw + b"\0ignored", "utf8", "strict"))
