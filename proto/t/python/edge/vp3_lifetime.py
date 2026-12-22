# SPDX-License-Identifier: MIT
import gc

log = []
rescued = []


class Resource:
    def __init__(self, value):
        self.value = value

    def __del__(self):
        log.append(self.value)
        if self.value == "rescue":
            rescued.append(self)


class Derived(Resource):
    pass


def observe(resource):
    log.append("observed")
    return resource.value


assert observe(Derived(9)) == 9
print(log)
items = (Resource(1), (Resource(2), Resource(3)), Resource(4))
held = items[0]
del items
print(log)
del held
print(log)
once = Resource("rescue")
del once
print(log, rescued[0].value)
rescued.clear()
gc.collect()
print(log)

record = {}
record["key"] = Resource("stored")
print(log)
record["key"] = Resource("replacement")
print(log)
del record["key"]
print(log)
