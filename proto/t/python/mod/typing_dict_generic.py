# SPDX-License-Identifier: MIT
from typing import TypedDict, get_type_hints
import warnings

Number = int
class Sample[T](TypedDict):
    item: T
    count: 'Number'

print(Sample.__parameters__, Sample[str].__args__, get_type_hints(Sample)['count'])
with warnings.catch_warnings(record=True) as seen:
    warnings.simplefilter("always")
    TypedDict("Empty")
    print(seen[0].category.__name__)

from typing import TypeVar, Generic
A = TypeVar('A')
B = TypeVar('B')
try:
    class Invalid(Sample[A], Generic[B]):
        pass
except TypeError:
    print('missing parameter')
