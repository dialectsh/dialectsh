# SPDX-License-Identifier: MIT
class Probe:
    def __await__(self):
        return self

    def __next__(self):
        return "tick"

    def throw(self, arg):
        print("delegate", arg is ValueError, arg == 123)
        raise StopIteration("handled")

async def stream(first):
    if first:
        try:
            yield 1
        except KeyError:
            pass
    yield await Probe()

for first in (False, True):
    for arg in (ValueError, 123):
        g = stream(first)
        op = g.asend(None)
        if first:
            try:
                op.send(None)
            except StopIteration as stop:
                print("first", stop.value)
            op = g.athrow(KeyError())
        print(op.send(None))
        try:
            op.throw(arg)
        except StopIteration as stop:
            print("yielded", stop.value)
