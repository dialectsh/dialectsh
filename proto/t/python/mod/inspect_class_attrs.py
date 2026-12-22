# SPDX-License-Identifier: MIT
import inspect
import types

class Parent:
    data = 7
    def method(self):
        pass
    @staticmethod
    def static():
        pass
    @classmethod
    def class_method(cls):
        pass
    @property
    def prop(self):
        return 9

class Child(Parent):
    def method(self):
        pass

wanted = {'data', 'method', 'static', 'class_method', 'prop'}
for attr in inspect.classify_class_attrs(Child):
    if attr.name in wanted:
        print(attr.name, attr.kind, attr.defining_class.__name__)

class Meta(type):
    def __dir__(cls):
        return ['virtual', 'dynamic', 'missing']
    def __getattr__(cls, name):
        if name in ('virtual', 'dynamic'):
            return 42
        raise AttributeError(name)

class Virtual(metaclass=Meta):
    @types.DynamicClassAttribute
    def dynamic(self):
        return 1

for attr in inspect.classify_class_attrs(Virtual):
    print(attr.name, attr.kind, attr.defining_class.__name__)

try:
    inspect.classify_class_attrs(42)
except (TypeError, AttributeError) as error:
    print(type(error).__name__)
