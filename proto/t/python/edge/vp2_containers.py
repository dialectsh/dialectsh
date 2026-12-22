# SPDX-License-Identifier: MIT
import operator


class Target:
    pass


class Index:
    def __index__(self):
        Target.__name__ = "Changed"
        return -1


class Broken:
    def __index__(self):
        raise ValueError("conversion failed")


for target in ((), "", b"", range(2), set(), frozenset(), object(), Target()):
    for key in (Broken(), Index(), "key", 1 << 90):
        for operation, extra in ((operator.delitem, ()), (operator.setitem, (None,))):
            try:
                operation(target, key, *extra)
            except Exception as exc:
                print(type(exc).__name__, str(exc))
