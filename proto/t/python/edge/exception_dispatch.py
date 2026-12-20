# SPDX-License-Identifier: MIT
events = []
class TaggedError(Exception):
    def __new__(cls, tag="default"):
        events.append(("new", tag))
        return super().__new__(cls, tag)

    def __init__(self, tag="default"):
        events.append(("init", tag))
        self.tag = tag

class Handler:
    def __enter__(self):
        return self

    def __exit__(self, cls, value, tb):
        print(cls is TaggedError, value.tag, value.args, value.__traceback__ is tb)
        return issubclass(cls, TaggedError)

with Handler():
    raise TaggedError

def f():
    try:
        yield 1
    except TaggedError as exc:
        yield exc.tag
g = f()
print(next(g), g.throw(TaggedError("injected")))
print(events)
class Bad(Exception):
    def __new__(cls):
        return 2
try:
    raise Bad
except TypeError:
    print("invalid instance")

class Root(BaseException):
    pass
try:
    raise Root
except Exception:
    print("unexpected")
except BaseException as e:
    print(repr(e))
