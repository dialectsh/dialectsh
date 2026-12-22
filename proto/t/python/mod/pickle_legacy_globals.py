# SPDX-License-Identifier: MIT
import pickle

for name in ("exceptions\nStandardError", "exceptions\nValueError", "UserDict\nUserDict", "Cookie\nSimpleCookie"):
    print(pickle.loads(b"c" + name.encode() + b"\n.").__name__)
