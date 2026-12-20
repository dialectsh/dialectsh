# SPDX-License-Identifier: MIT
class Index:
    def __index__(self):
        print("index")
        return 3


class Recorder:
    def __getitem__(self, selection):
        print(type(selection) is slice, repr(selection))
        return selection.indices(8)


print(Recorder()[::-1], Recorder()[False:6:2])
for s in (slice(3), slice(None, None, -1), slice(-12, 12, 3), slice(False, True)):
    print(s, s.start, s.stop, s.step, s.indices(5), "abcde"[s])
print(slice(Index(), None).indices(Index()))
print(slice(1) == slice(None, 1, None), slice(1, 2) < slice(2, 1))
d = {slice(1, 4): "seen"}
print(d[slice(1, 4)])
try:
    d[slice([])] = 0
except TypeError:
    print("unhashable")
for s, n in [(slice(None, None, 0), 2), (slice(1), -1)]:
    try:
        s.indices(n)
    except ValueError:
        print("invalid")
for cls, obj in [(map, map(str, [1])), (zip, zip([1])), (filter, filter(None, [1])),
                 (enumerate, enumerate([1]))]:
    print(type(obj), type(iter(obj)) is cls, isinstance(obj, cls), list(obj))
