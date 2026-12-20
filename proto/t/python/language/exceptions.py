# SPDX-License-Identifier: MIT
class Detail:
    def summary(self):
        return f"{self.code} {self.args[0]}"

class Rejected(Detail, ValueError):
    __slots__ = "code"
    def __init__(self, msg="bad", *, code=42):
        super().__init__(msg.upper())
        self.code = code
        self.transient = False

    def __str__(self):
        return self.summary()

for value in (Rejected, Rejected("wrong", code=9)):
    try:
        try:
            raise KeyError("key")
        except LookupError as first:
            raise value from first
    except ValueError as exc:
        print(type(exc).__name__, isinstance(exc, Detail), isinstance(exc, BaseException))
        print(exc.args, exc.args is exc.args, str(exc), repr(exc), vars(exc))
        print(str(exc.__cause__), exc.__context__ is exc.__cause__, exc.__suppress_context__)
        exc.add_note("first")
        exc.add_note("second")
        print(exc.__notes__, exc.with_traceback(None) is exc, exc.__traceback__)
        exc.args = ["changed", False]
        print(exc.args, exc)

class End(StopIteration):
    def __init__(self):
        super().__init__(False)
        self.args = (4,)

e = End()
print(e.value, e.args)
e.value = 3
print(e.value, e.args)
del e.value
print(e.value)

class FromNew(Exception):
    def __init__(self, *values):
        self.text = str(self.args)

ex = FromNew(1, "two")
print(ex.text, ex.__dict__)
print(issubclass(Rejected, (TypeError, Exception)), Rejected.__mro__[-3:])
for attr, value in [("__context__", 1), ("__cause__", False), ("__traceback__", []),
                   ("__suppress_context__", 1), ("args", None)]:
    try:
        setattr(ex, attr, value)
    except TypeError:
        print("rejected", attr)
