# SPDX-License-Identifier: MIT
import os
class Path(os.PathLike):
    def __fspath__(self):
        return "sample"
print(os.name, os.fspath(Path()), os.getpid() > 0, os.getuid() >= 0, os.cpu_count() > 0)
key = "DSH_PY_TEST_ENV_B1"
os.environ[key] = "one"
os.putenv(key, "two")
print(os.getenv(key), os.environ.pop(key), os.getenv(key, False), len(os.urandom(7)))
