# SPDX-License-Identifier: MIT
class Manager:
    def __init__(self, name, suppress):
        self.name = name
        self.suppress = suppress

    def __enter__(self):
        print("enter " + self.name)
        return self.name

    def __exit__(self, typ, value, trace):
        if typ is None:
            print("normal " + self.name)
        else:
            print("error " + self.name)
        return self.suppress


def action():
    with Manager("outer", False) as outer, Manager("inner", True) as inner:
        print(outer + inner)
        raise ValueError("inside")
    with Manager("returning", False):
        return "returned"


print(action())
