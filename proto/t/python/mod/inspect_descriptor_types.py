# SPDX-License-Identifier: MIT
import inspect, datetime, collections, types

class Action:
    def __call__(self, obj):
        return obj

print(inspect.ismethod(types.MethodType(Action(), 5)))
print(inspect.isbuiltin(object().__eq__), inspect.ismethodwrapper(object().__eq__))
print(inspect.ismemberdescriptor(datetime.timedelta.days))
print(datetime.timedelta.days.__get__(datetime.timedelta(3)))
d = collections.defaultdict(list)
print(inspect.isdatadescriptor(type(d).default_factory), d['a'])
d.default_factory = int
print(d['b'])
del d.default_factory
print(d.default_factory)
