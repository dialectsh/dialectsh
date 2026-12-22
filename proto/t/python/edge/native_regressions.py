# SPDX-License-Identifier: MIT
import inspect
import json
import pickle
import weakref

print(weakref.ProxyType.__module__, weakref.ProxyType.__qualname__)
print(weakref.CallableProxyType.__module__, weakref.CallableProxyType.__qualname__)
print(inspect.signature(weakref.getweakrefs))
print(inspect.signature(weakref.getweakrefcount))

class Items(list):
    pass

value = Items([1, 2])
proxy = weakref.proxy(value)
for protocol in range(pickle.HIGHEST_PROTOCOL + 1):
    result = pickle.loads(pickle.dumps(proxy, protocol))
    print(type(result) is Items, result)

class Bad:
    def __reduce__(self):
        collection.clear()
        return (Bad, ())

for protocol in range(pickle.HIGHEST_PROTOCOL + 1):
    collection = {Bad(): 1, Bad(): 2}
    try:
        pickle.dumps(collection, protocol)
    except RuntimeError as exc:
        print(str(exc))

import importlib
old = json.JSONDecodeError
importlib.reload(json)
json.decoder.JSONDecodeError = old
try:
    json.decoder.scanstring('"\\q"', 1)
except old:
    print('decoder error class')

from collections.abc import Buffer, MutableMapping
print(inspect.signature(Buffer.__buffer__))
parameters = inspect.signature(MutableMapping.pop).parameters
print(list(parameters), type(parameters['default'].default) is object)
