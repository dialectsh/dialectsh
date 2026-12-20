# SPDX-License-Identifier: MIT
class Manager:
    def __enter__(self):
        pass

    def __exit__(self, cls, value, tb):
        raise KeyError("during cleanup")


with Manager():
    print("before cleanup")
