# SPDX-License-Identifier: MIT
def series():
    try:
        try:
            value = yield "ready"
            print(value)
            yield "waiting"
        except ValueError:
            yield "caught"
    finally:
        print("cleanup")


g = series()
print(next(g))
print(g.send(False))
print(g.throw(ValueError("replace")))
print(g.close())
print(g.close())
