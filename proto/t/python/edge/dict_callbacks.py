# SPDX-License-Identifier: MIT
class Alias:
    def __init__(self, value):
        self.value = value

    def __hash__(self):
        print("hash", self.value)
        return hash(self.value)

    def __eq__(self, other):
        print("compare", self.value)
        if isinstance(other, Alias):
            other = other.value
        return self.value == other


d = {True: "original"}
d[Alias(1)] = 0
print(d, d.get(Alias(1)))
k = Alias(12)
print(d.setdefault(k, False))
print(d.setdefault(Alias(12), True))
print(d[12], list(d.values()), d.pop(Alias(12)))
print(d)


class Victim:
    def __hash__(self):
        return 9

    def __eq__(self, other):
        del d[self]
        d[9] = "fresh"
        return True


d[Victim()] = "stale"
print(d[9], d)


class Unhashable:
    def __eq__(self, other):
        return False


try:
    d[Unhashable()] = 42
except TypeError:
    print("unhashable")


class Broken:
    def __hash__(self):
        return 1

    def __eq__(self, other):
        raise ValueError


try:
    d[Broken()] = 42
except ValueError:
    print("unchanged", d)
