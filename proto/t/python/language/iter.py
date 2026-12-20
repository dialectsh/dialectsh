# SPDX-License-Identifier: MIT
print(list(range(2, 9, 3)))
print(list(range(7, 0, -3)))
print(5 in range(-1, 10, 3), 6 in range(-1, 10, 3))
print(list(iter("Aé")))
print("é" in "Aé", 2 in {1, 2}, "x" in {"x": 1})

it = iter([False, None])
print(iter(it) is it)
print(next(it), next(it), next(it, "exhausted"))

values = [1, *range(2, 6), 6]
first, *middle, last = values
print(first, middle, last)
after, before = reversed([2, 3])
print(after, before)


class Counter:
    def __init__(self):
        self.i = 0

    def __iter__(self):
        return self

    def __next__(self):
        if self.i == 3:
            raise StopIteration
        value = self.i
        self.i += 1
        return value


class Sequence:
    def __getitem__(self, index):
        if index >= 2:
            raise IndexError
        return index + 10


print(list(Counter()))
print(list(Sequence()))
print(list(enumerate(["x", "y"], start=3)))
print(list(zip(range(3), ["a", "b"])))
try:
    list(zip([1], [], strict=True))
except ValueError:
    print("strict length mismatch")


def add(a, b):
    return a + b


def odd(x):
    return x % 2


print(list(map(add, [1, 2, 3], [10, 20])))
print(list(filter(odd, range(6))))
print(list(filter(None, [0, False, "x", 1])))
print(sum(range(5), start=10), all([]), any([0, "", 42]))
