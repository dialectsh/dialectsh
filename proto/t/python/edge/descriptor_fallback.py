# SPDX-License-Identifier: MIT
class Missing:
    def __get__(self, obj, cls):
        raise AttributeError("get")


class Item:
    missing = Missing()

    def __getattr__(self, name):
        return "fallback:" + name


obj = Item()
print(obj.missing)
obj.missing = False
print(obj.missing)
del obj.missing
print(obj.missing)
