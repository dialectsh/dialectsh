# SPDX-License-Identifier: MIT
type Sequence[T] = list[T]
print(Sequence, Sequence.__name__, Sequence.__module__, Sequence.__type_params__)
print(Sequence.__parameters__, Sequence.__value__, Sequence[int], Sequence[int].__args__)
print(Sequence[int].__origin__ is Sequence, Sequence.__value__[str], list[Sequence][float])

class Box[T]:
    item = T

    def types[U](self, other: U) -> T:
        return T, U

print(Box.__type_params__, Box.__parameters__, Box.item, repr(Box.item), Box.item.__name__)
print(type(Box.item).__name__, Box.item.__module__, Box.types.__annotations__, Box().types(1))
print(Box[int], Box[int]().__orig_class__, Box[int].__args__, Box[int].__parameters__)
print(Box[int].__origin__ is Box, Box[int] is Box[int], type(Box[int]).__name__)

class IntegerBox(Box[int]):
    pass

print(IntegerBox.__orig_bases__, IntegerBox.__parameters__, Box.__bases__)

class Pair[A, B=int]:
    __slots__ = ()

print(Pair[str], Pair[str]().__class__.__name__)
for key in [(), (str, bytes, int)]:
    try:
        Pair[key]
    except TypeError as exc:
        print(type(exc).__name__)

def choose[T: int, U: (str, bytes) = str](a: T) -> U:
    return T, U

print(choose.__type_params__, choose.__annotations__, choose(2), choose.__code__.co_freevars)
for v in choose.__type_params__:
    print(v.__name__, v.__bound__, v.__constraints__, v.__default__, v.has_default(), v.__infer_variance__)

type Variadic[*Ts] = tuple[*Ts]
print(Variadic.__parameters__, Variadic.__type_params__, Variadic.__value__)
print(Variadic.__value__.__parameters__, Variadic.__value__[int, str])
type Maybe[T] = T | None
print(Maybe.__value__, Maybe.__value__.__parameters__, Maybe.__value__[int])
type Either[T] = T | int
print(Either.__value__, Either.__value__[int], Either.__value__[str])
type Callable[**P] = P
print(Callable.__parameters__, Callable.__value__.__name__)
print('T' in globals(), 'P' in globals(), type(Sequence).__name__)
