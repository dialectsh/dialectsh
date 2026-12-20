# SPDX-License-Identifier: MIT
def child():
    try:
        value = yield "child"
        return value
    finally:
        print("child final")


def parent():
    try:
        result = yield from child()
        yield result
    finally:
        print("parent final")


g = parent()
print(next(g))
print(g.send(9))
g.close()
g = parent()
print(next(g))
g.close()
