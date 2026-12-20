# SPDX-License-Identifier: MIT
def source():
    for x in map(next, [iter([1]), iter([])]):
        yield x

print(list(source()))
it = map(next, [iter([]), iter([2])])
print(list(it))
print(next(it))
it = filter(next, [iter([]), iter([3, 4])])
print(list(it))
print(next(next(it)))
