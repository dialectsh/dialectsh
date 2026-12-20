# SPDX-License-Identifier: MIT
import gzip, tarfile
for opener, mode in [(gzip.open, "wb"), (tarfile.open, "w:gz")]:
    with open("archive", "wb") as f:
        f.write(b"original")
    try:
        opener("archive", mode, mode=mode)
    except TypeError:
        pass
    print(open("archive", "rb").read() == b"original")
