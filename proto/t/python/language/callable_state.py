# SPDX-License-Identifier: MIT
class Owner:
    def visit(self):
        return self.visit.ready

    visit.ready = False


obj = Owner()
print(obj.visit())
setattr(Owner.visit, "ready", 8)
print(obj.visit())
del Owner.visit.ready
print(hasattr(obj.visit, "ready"))


def fetch():
    if fetch.open:
        fetch.open = False
        print(next(fetch.stream, "inner exhausted"))
        return 3
    return None


fetch.open = True
fetch.stream = iter(fetch, None)
print(next(fetch.stream, "outer exhausted"))
