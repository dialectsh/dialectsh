# SPDX-License-Identifier: MIT
class Owner:
    count = 7
    def namespace(self):
        nonlocal __classdict__
        return __classdict__
    def source(self):
        return __class__.__name__, __classdict__["count"]

o = Owner()
d = o.namespace()
print(o.source(), d == vars(Owner), Owner.source.__code__.co_freevars)
Owner.count = 8
print(d["count"], o.source())
d["extra"] = False
print(o.extra)
del d["extra"]
print("extra" in vars(Owner))
Owner.flag = 1
print(hasattr(o, "extra"))
setattr(o, "__debug__", 1)
o.__debug__ += 1
print(o.__debug__, __debug__)
del o.__debug__
print(hasattr(o, "__debug__"))
