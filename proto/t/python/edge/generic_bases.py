# SPDX-License-Identifier: MIT
events = []


class Base:
    def __class_getitem__(cls, key):
        return type(list[int])(cls, key)


class Replace:
    def __mro_entries__(self, bases):
        self.seen = bases
        events.append("bases")
        return ()


hook = Replace()


class Child(hook, Base[str]):
    events.append("class")


assert hook.seen is Child.__orig_bases__
assert Child.__orig_bases__[1].__origin__ is Base
assert issubclass(Child, Base)
print(events, Child[int], Child[int]().__orig_class__)


class Invalid:
    def __mro_entries__(self, bases):
        return [Base]


try:
    class Broken(Invalid()):
        events.append("unreachable")
except TypeError:
    print(events)
