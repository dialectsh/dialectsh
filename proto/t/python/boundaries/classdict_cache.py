# SPDX-License-Identifier: MIT
# CPython 3.13.18 retains a cached class attribute until a regular class
# mutation invalidates it. The python frontend invalidates immediately on a direct write.
class C:
    def namespace(self):
        return __classdict__

obj = C()
ns = obj.namespace()
ns["field"] = 1
print(obj.field)
del ns["field"]
print(hasattr(obj, "field"), "field" in vars(C))
C.refresh = True
print(hasattr(obj, "field"))
