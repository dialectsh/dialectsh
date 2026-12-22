# SPDX-License-Identifier: MIT
import tarfile, io

try:
    tarfile.open(fileobj=io.BytesIO(b"plain text"), mode="r:gz")
except tarfile.ReadError as exc:
    print(exc)
