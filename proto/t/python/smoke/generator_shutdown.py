# SPDX-License-Identifier: MIT
import atexit


def held():
    with open(__file__) as stream:
        try:
            yield stream
        finally:
            print("shutdown", stream.closed)


pending = held()
print(next(pending).closed)
atexit.register(print, "atexit")
print("end")
