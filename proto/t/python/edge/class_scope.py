# SPDX-License-Identifier: MIT
def factory(label):
    class Named:
        caption = label

        def __init__(self):
            self.history = []

        def observe(self):
            self.history.append(__class__.__name__)
            return self.history, label

    return Named


First = factory("one")
Second = factory("two")
print(First is Second, First.caption, Second.caption)
print(First().observe(), Second().observe())


def shadow():
    class Parent:
        def identity(self):
            return "parent"

    class Child(Parent):
        def identity(self):
            super = lambda: "local"
            return super()

    return Child().identity()


print(shadow())
