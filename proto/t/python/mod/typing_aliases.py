# SPDX-License-Identifier: MIT
import typing as t
for x in (t.List[int], t.ClassVar[str], t.Dict[str, "Node"], t.Annotated[int, "id"]):
    print(isinstance(x, t._GenericAlias), t.get_origin(x), t.get_args(x))
    print(x.__origin__, x.__args__)
print(t.Annotated[t.Annotated[str, 1], 2].__metadata__)
print(t.ForwardRef("Node").__forward_arg__)
T = t.TypeVar("T")
class Box(t.Generic[T]):
    pass
for x in (t.Generic[T], Box[int], t.Optional[str], t.Annotated[int, 1], list[str]):
    print(isinstance(x, t._GenericAlias), x.__class__ is t._GenericAlias)
print(Box[int].__origin__ is Box)
