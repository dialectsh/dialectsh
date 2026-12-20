# SPDX-License-Identifier: MIT
class Source:
    def __iter__(self):
        return self

    def __next__(self):
        return "started"


class Forward(Source):
    def throw(self, token):
        print("forward", token, outer.gi_running)
        return token


class Missing(Source):
    @property
    def throw(self):
        print("lookup", outer.gi_suspended)
        raise AttributeError


class Broken(Source):
    @property
    def throw(self):
        raise KeyError


def relay(it):
    yield from it


outer = relay(relay(Forward()))
print(next(outer))
for token in (123, False, None, KeyError, ValueError("carried")):
    assert outer.throw(token) is token
outer.close()
for source, error in ((Missing(), TypeError), (Broken(), KeyError)):
    outer = relay(source)
    print(next(outer))
    try:
        outer.throw(123)
    except error:
        print(error.__name__, outer.gi_suspended, next(outer))
    outer.close()
