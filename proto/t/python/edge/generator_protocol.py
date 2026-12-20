# SPDX-License-Identifier: MIT
class Sequence:
    def __iter__(self):
        try:
            sent = yield 1
            yield sent
            return False
        finally:
            print("released")


def delegator():
    result = yield from Sequence()
    print("result", result)
    raise StopIteration("broken")


stream = delegator()
print(next(stream))
print(stream.send(0))
try:
    next(stream)
except RuntimeError as err:
    print(type(err.__cause__).__name__, err.__context__ is err.__cause__)
    print(err.__cause__.value, err.__suppress_context__)
print(next(stream, "done"))
