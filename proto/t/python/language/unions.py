# SPDX-License-Identifier: MIT
class Marker:
    pass


class Selected(Marker):
    pass


choice = int | str | None
other = None | (int | str) | str
print(choice, choice.__args__, choice.__parameters__, type(choice))
print(other, other == choice, hash(choice) == hash(other))
assert int | int is int
assert None | type(None) is type(None)
assert {choice: "same"}[other] == "same"
assert len({choice, other}) == 1
print([isinstance(item, choice) for item in (1, True, "", None, 2.5, [])])
print(issubclass(Selected, str | Marker), isinstance(Selected(), Marker | None))
print(str | Marker)
for invalid in (lambda: int | 1, lambda: None | None, lambda: issubclass(choice, object)):
    try:
        invalid()
    except TypeError:
        print("invalid")


class Right:
    def __ror__(self, value):
        return "reflected"


print(choice | Right())
