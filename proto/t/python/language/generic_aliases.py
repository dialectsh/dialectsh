# SPDX-License-Identifier: MIT
def collect(first: list[int], *tail: *tuple[int, ...]) -> dict[str, list[int] | None]:
    return {"items": first + list(tail)}


print(collect.__annotations__)
print(collect([1], 2, 3))
alias = dict[str, tuple[int, ...]]
print(alias, type(alias), alias.__origin__, alias.__args__, alias.__parameters__)
print(alias.__module__, alias.__name__, alias.__mro_entries__(()))
assert alias == dict.__class_getitem__((str, tuple[int, ...]))
assert hash(alias) == hash(dict[str, tuple[int, ...]])
assert {alias | None: 1}[None | dict[str, tuple[int, ...]]] == 1
assert alias is not dict[str, tuple[int, ...]]
assert callable(alias) and not callable(alias | str)
print(alias(value=3), list[str]([1, 2]), tuple[int]("abc"), set[float]())
print(tuple[()], tuple["Node", ...], type[int], enumerate[str], list[None])
print(*tuple[str, ...])
print(tuple[*tuple[int, ...]])
assert ... is Ellipsis

# Union checks stop at the first successful type, even if a later arm
# would be invalid when used as the second argument on its own.
print(isinstance("a", str | list[int]), issubclass(bool, int | alias))
for invalid in (
    lambda: isinstance([], list[int]),
    lambda: isinstance(2, alias | int),
    lambda: issubclass(dict, str | alias),
    lambda: issubclass(list[int], object),
    lambda: int[str],
    lambda: alias[float],
    lambda: hash(list[[]]),
):
    try:
        invalid()
    except TypeError:
        print("invalid")
