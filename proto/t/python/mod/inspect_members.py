# SPDX-License-Identifier: MIT
import inspect

class Entry:
    def __dir__(self):
        return ['cost', 'cost']

    @property
    def cost(self):
        return 12

print(inspect.getmembers(Entry()))
print(inspect.getmembers_static(Entry())[0][1] is Entry.cost)
