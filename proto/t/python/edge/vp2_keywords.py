# SPDX-License-Identifier: MIT
def accept(*, k):
    return k


class Name(str):
    def __hash__(self):
        if getattr(self, "hashed", False):
            raise AssertionError
        self.hashed = True
        return str.__hash__(self)


values = {Name("k"): 5}
print(accept(**values))
for call in (
    lambda: accept(k=1, **values),
    lambda: id(2, obj=3),
    lambda: list.extend(values=[]),
    lambda: list.extend(None, items=[]),
    lambda: [].extend(items=[]),
    lambda: dict.copy({}, source=[]),
    lambda: min([], extra=1),
    lambda: max(4, 5, default=7),
    lambda: max(bogus=4),
    lambda: bin(3, x=1),
):
    try:
        call()
    except TypeError as exc:
        print(exc)
print(min.__name__, max.__name__, min([], default=False))
