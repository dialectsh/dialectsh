# SPDX-License-Identifier: MIT
class Trace:
    def __enter__(self):
        pass

    def __exit__(self, cls, error, tb):
        print(cls.__name__, tb is None)
        return True


with Trace():
    raise ValueError
