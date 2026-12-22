# SPDX-License-Identifier: MIT
import typing
import warnings

class Stream(typing.Protocol):
    name: str
    def read(self): ...

print(sorted(typing._get_protocol_attrs(Stream)))
print(typing._idfunc("text"))
with warnings.catch_warnings(record=True) as events:
    warnings.simplefilter("always")
    @typing.no_type_check_decorator
    def wrap(fn):
        return fn
    T = typing.TypeVar("T")
    print(wrap.__name__, typing._collect_parameters((list[T],)))
    print([w.category.__name__ for w in events])
try:
    typing.assert_never("ø" * 250)
except AssertionError as exc:
    print(len(str(exc)))
