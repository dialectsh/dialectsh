# SPDX-License-Identifier: MIT
class Rows(list[int]):
    label: str = "rows"


print(Rows.__orig_bases__, Rows.__bases__, Rows.__annotations__)
rows = Rows[str]([1, 2])
rows.append(3)
print(rows, rows.__orig_class__, rows.label)
assert isinstance(rows, list) and issubclass(Rows, list)
assert Rows[str].__origin__ is Rows


class Index(dict[str, Rows | None]):
    pass


print(Index.__orig_bases__, Index(first=rows))
assert Index.__bases__ == (dict,)


class Named(Rows):
    def __class_getitem__(cls, key):
        return cls.__name__, key


print(Named["field"])


def annotated():
    pass


storage = Index()
annotated.__annotations__ = storage
assert annotated.__annotations__ is storage
