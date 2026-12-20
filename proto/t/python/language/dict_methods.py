# SPDX-License-Identifier: MIT
class Key:
    def __hash__(self):
        print("hash")
        return 17


key = Key()
shared = []
source = {True: False, "shared": shared, key: shared}
keys = source.keys()
entries = iter(source.items())
print(next(entries))
snapshot = source.copy()
print(snapshot is source, snapshot.__getitem__(1), snapshot.__contains__(None))
print(next(entries)[1] is shared, snapshot.__getitem__(key) is shared)
removed = snapshot.popitem()
print(removed[0] is key, removed[1] is shared, source.__contains__(key))
shared.append("updated")
print(list(snapshot), snapshot.popitem(), snapshot.popitem())

print(source.clear(), len(keys), snapshot.clear())
try:
    next(entries)
except RuntimeError:
    print("clear invalidated iterator")

source.clear()
source["first"] = None
source["last"] = False
entries = iter(source.values())
print(next(entries), source.popitem(), list(keys))
try:
    next(entries)
except RuntimeError:
    print("popitem invalidated iterator")

for method in (
    lambda: snapshot.popitem(),
    lambda: source.__getitem__("missing"),
    lambda: source.__contains__([]),
    lambda: source.__getitem__(key="first"),
    lambda: source.clear(0),
    lambda: source.copy(0),
    lambda: source.popitem(0),
):
    try:
        method()
    except (KeyError, TypeError) as error:
        print(type(error).__name__)


class ReplacingKey:
    def __hash__(self):
        return 41

    def __eq__(self, value):
        source.clear()
        source[41] = "replacement"
        return True


source[ReplacingKey()] = "original"
print(source.__getitem__(41), list(keys))
