# SPDX-License-Identifier: MIT
def names(code):
    print(code.co_name, code.co_cellvars, code.co_freevars)


def factory(source, z, a):
    # The first iterator is created in the defining scope. Only the inner
    # iterable, captured parameters and selected iteration name need cells.
    callbacks = (lambda: (z, a, row) for row in source for _ in copies)
    copies = range(2)
    return callbacks


names(factory.__code__)
callbacks = factory([1, 2], 3, 4)
code = callbacks.gi_code
assert code is factory([], 5, 6).gi_code
names(code)
fn = next(callbacks)
names(fn.__code__)
print(fn(), [f() for f in callbacks])
assert callbacks.gi_code is code


def nested(value):
    def stream():
        local = value
        yield lambda: local
        local += 1
        raise RuntimeError

    return stream


stream = nested(7)
assert stream.__code__ is nested(8).__code__
g = stream()
assert g.gi_code is stream.__code__
names(g.gi_code)
read = next(g)
print(read())
try:
    next(g)
except RuntimeError as err:
    frame = err.__traceback__.tb_next.tb_frame
    print(read(), frame.f_code is g.gi_code, frame.f_code.co_firstlineno)


def inline(arg):
    return [lambda: (arg, i) for i in [3]][0]


names(inline.__code__)
names(inline(4).__code__)


def container(token):
    class Nested:
        def method(self):
            return __class__, token

    def idle():
        nonlocal token

    def annotated():
        item: token

    return Nested, idle, annotated


names(container.__code__)
cls, idle, annotated = container(1)
names(cls().method.__code__)
names(idle.__code__)
names(annotated.__code__)
