# SPDX-License-Identifier: MIT
from typing import (Any, Optional, Union, List, Dict, Tuple, Set, Callable,
    Iterable, Iterator, Generator, TypeVar, Generic, Protocol, NamedTuple,
    TypedDict, Literal, Final, ClassVar, cast, overload, TYPE_CHECKING, get_type_hints)
T = TypeVar('T')
class Box(Generic[T]):
    def __init__(self, value: T):
        self.value = value
class Shape(Protocol):
    def area(self) -> float: ...
@overload
def f(x: int) -> int: ...
def f(x: List[int]) -> Optional[str]:
    return None
print(Box[int](4).value, cast(int, False), TYPE_CHECKING)
print(get_type_hints(f))
print(Union[int,str], Callable[[str],bool], Dict[str,Tuple[int,...]], Literal["x"])
class Point(NamedTuple):
    x: int
    y: int = 0
class Info(TypedDict):
    name: str
print(Point(4), Point(3,4).x, Info(name='abc'))
Pair = NamedTuple('Pair', [('a',int),('b',str)])
print(Pair(1,'x'))
from typing import ParamSpec
P = ParamSpec("P")
print(T, List[T], P.args, P.kwargs)
