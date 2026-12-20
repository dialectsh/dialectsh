# SPDX-License-Identifier: MIT
def cleaned_return():
    try:
        return "returned"
    finally:
        print("finally")


print(cleaned_return())
try:
    try:
        raise ValueError("first")
    except ValueError:
        print("caught")
        raise
    finally:
        print("reraising")
except Exception:
    print("outer")

try:
    print("body")
except ValueError:
    print("unreachable")
else:
    print("else")


class Manager:
    def __enter__(self):
        print("enter")
        return "resource"

    def __exit__(self, cls, error, traceback):
        if cls is ValueError:
            print("suppressed")
            return True
        print("exit")
        return False


with Manager() as resource:
    print(resource)
    raise ValueError("hidden")
print("continued")


def child():
    try:
        supplied = yield "ready"
        print(supplied)
        try:
            yield False
        except ValueError:
            yield "caught inside"
        return "child result"
    finally:
        print("child cleanup")


def parent():
    result = yield from child()
    print(result)
    return 17


g = parent()
print(next(g))
print(g.send(False))
print(g.throw(ValueError("injected")))
try:
    next(g)
except StopIteration as exhausted:
    print(exhausted.value)

g = parent()
print(next(g))
print(g.close())


def escapes_stop():
    yield "started"
    raise StopIteration("fault")


g = escapes_stop()
print(next(g))
try:
    next(g)
except RuntimeError:
    print("converted")
