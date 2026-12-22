# SPDX-License-Identifier: MIT
from abc import ABC


class Interface(ABC):
    pass


class Registered:
    pass


Interface.register(Registered)


class Proxy:
    @property
    def __class__(self):
        if isinstance(answer, BaseException):
            raise answer
        return answer


proxy = Proxy()
for answer in (Registered, AttributeError(), RuntimeError(), None, False):
    for target in (Interface, Registered, Proxy):
        try:
            print(isinstance(proxy, target))
        except Exception as exc:
            print(type(exc).__name__, exc is answer)

Interface.register(Proxy)
for answer in (int, AttributeError(), RuntimeError()):
    try:
        print(isinstance(proxy, Interface))
    except RuntimeError as exc:
        print(exc is answer)
