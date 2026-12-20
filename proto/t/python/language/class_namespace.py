# SPDX-License-Identifier: MIT
class Marker:
    def __get__(self, obj, owner):
        return "bound"


class Root:
    inherited = 7


class Child(Root):
    enabled = False
    marker = Marker()


view = Child.__dict__
print(type(view).__name__, "inherited" in view, view.get("enabled", True))
print(Child.marker, isinstance(view["marker"], Marker))
print(view is Child.__dict__, view == Child.__dict__)
keys = view.keys()
Child.enabled = True
Child.new = 9
print(view["enabled"], dict(view)["new"], "new" in keys)
del Child.new
print("new" in keys, view.get("new", 17))
try:
    view["other"] = 0
except TypeError:
    print("read only")
try:
    del Child.__dict__
except AttributeError:
    print("protected")


def build():
    score = 2

    class Result:
        nonlocal score
        score *= 4
        def read(self):
            return score

    return Result


result = build()
print("score" in result.__dict__, result().read())
