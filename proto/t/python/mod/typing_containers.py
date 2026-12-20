# SPDX-License-Identifier: MIT
import typing as t
import collections.abc as abc
import os
for alias, origin in [(t.Iterable[str], abc.Iterable), (t.MutableSet[int], abc.MutableSet),
                      (t.AsyncGenerator[int, None], abc.AsyncGenerator),
                      (abc.Sequence[str], abc.Sequence), (os.PathLike[str], os.PathLike)]:
    print(t.get_origin(alias) is origin, alias.__origin__ is origin, t.get_args(alias))
print(t.List["Row"] == t.List["Row"])
print(t.SupportsFloat.__name__, t.SupportsInt.__name__, t.SupportsIndex.__name__)
