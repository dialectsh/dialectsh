# SPDX-License-Identifier: MIT
for path in ["a/b.tar.gz", ".env", "plain"]:
    print(path.rsplit("/", 1)[-1].removesuffix(".gz").removeprefix("."))
