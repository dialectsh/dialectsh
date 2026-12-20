# SPDX-License-Identifier: MIT
for args in ((5,), (5, "error"), (5, "error", "a", None, "b")):
    exc = OSError(*args)
    print(exc.args, str(exc))
