# SPDX-License-Identifier: MIT
def run():
    class LocalError(ValueError):
        pass

    print("before local exception")
    raise LocalError("payload\nTraceback (most recent call last):\nTypeError")


run()
