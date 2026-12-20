# SPDX-License-Identifier: MIT
import inspect


class Meta(type):
    @staticmethod
    def __call__(token):
        pass


class Factory(metaclass=Meta):
    def __init__(self, value):
        pass


class Init:
    @staticmethod
    def __init__(value):
        pass


class New:
    @classmethod
    def __new__(owner, cls, value):
        pass


for cls in (Factory, Init, New):
    print(inspect.signature(cls))
