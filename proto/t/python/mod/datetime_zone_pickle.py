# SPDX-License-Identifier: MIT
import datetime
import pickle

class Zone(datetime.tzinfo):
    __slots__ = ("label",)
    def __init__(self, label):
        self.label = label
    def __getinitargs__(self):
        return (self.label,)

zone = Zone("west")
print(zone.__reduce__()[1:])
for p in (0, 1, 5):
    print(pickle.loads(pickle.dumps(zone, p)).label)
