# SPDX-License-Identifier: MIT
import typing as t

for form in (t.List, t.Dict[str, int], t.Tuple, t.Set[int], t.Type,
             t.FrozenSet, t.Iterable[int], t.Generator, t.AsyncGenerator):
    try:
        form()
    except TypeError:
        print("rejected")

class Numbers(t.List[int]):
    pass

print(Numbers([1, 2]))
