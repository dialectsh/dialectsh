# SPDX-License-Identifier: MIT
class It:
    def __iter__(self):
        return self

    def __next__(self):
        if self.used:
            raise StopIteration
        self.used = True
        return 1

    used = False

class E(Exception):
    def __init__(self):
        super().__init__()
        print("reenter", action(g))

def gen():
    yield from It()
    value = yield 2
    print("unexpected", type(value).__name__)

for action in (lambda obj: obj.close(), next):
    g = gen()
    print(next(g))
    try:
        g.throw(E)
    except Exception as exc:
        print(type(exc).__name__)

class Pause:
    def __await__(self):
        yield "tick"

async def agen():
    try:
        op.send(None)
    except ValueError as exc:
        print("inner", type(exc).__name__)
    await Pause()
    yield "v"

a = agen()
op = a.asend(None)
print(op.send(None), a.ag_running)
try:
    op.send(None)
except Exception as exc:
    print("outer", type(exc).__name__)

# Normalization can move the outer generator into a different delegation.
# The newly reached child must not intercept this exception.
class Advance(Exception):
    def __init__(self):
        next(g)

def child():
    try:
        yield 2
    except Advance:
        yield "wrong recipient"

def outer(delegated):
    if delegated:
        yield from It()
    else:
        yield 1
    yield from child()

for delegated in (False, True):
    g = outer(delegated)
    next(g)
    try:
        print(g.throw(Advance))
    except Advance:
        print("outer")
