# SPDX-License-Identifier: MIT
RealStop = StopIteration


class StopIteration(Exception):
    pass


class It:
    def __iter__(self):
        return self

    def __next__(self):
        raise StopIteration()


try:
    print(list(It()))
except StopIteration:
    print("caught")


def numbers():
    yield 1
    raise StopIteration()


it = numbers()
print(next(it))
try:
    next(it, "default")
except StopIteration:
    print("from generator")


class End(RealStop):
    pass


class Done(It):
    def __next__(self):
        raise End()


print(next(Done(), "default"), list(Done()))


class IndexError(Exception):
    pass


class Sequence:
    def __getitem__(self, index):
        raise IndexError()


try:
    list(Sequence())
except IndexError:
    print("from sequence")


class Missing(AttributeError):
    pass


class Wrapped:
    @property
    def missing(self):
        raise Missing()

    def __getattr__(self, name):
        return "fallback " + name


print(Wrapped().missing)


class AttributeError(Exception):
    pass


class Broken(Wrapped):
    @property
    def missing(self):
        raise AttributeError()


try:
    print(Broken().missing)
except AttributeError:
    print("not missing")
