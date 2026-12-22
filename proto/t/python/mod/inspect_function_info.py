# SPDX-License-Identifier: MIT
import inspect

def sample(x, /, y=4, *rest, flag=False, **opts):
    pass

class Proxy:
    __name__ = "sample"
    __code__ = sample.__code__
    __defaults__ = sample.__defaults__
    __kwdefaults__ = sample.__kwdefaults__
    __annotations__ = None
    def __call__(self, *args, **kwargs):
        return sample(*args, **kwargs)

print(inspect.signature(Proxy()))
del Proxy.__defaults__
print(inspect.signature(Proxy()))
