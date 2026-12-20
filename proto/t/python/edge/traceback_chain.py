# SPDX-License-Identifier: MIT
def fail():
    raise ValueError("boom")


def wrapper():
    try:
        fail()
    except ValueError:
        raise


def show(tb):
    while tb is not None:
        print(tb.tb_frame.f_code.co_name, tb.tb_lineno)
        tb = tb.tb_next


class Observe:
    def __enter__(self):
        pass

    def __exit__(self, cls, value, tb):
        print(cls.__name__, tb is value.__traceback__)
        show(tb)
        return True


with Observe():
    wrapper()


def gen():
    yield 1
    fail()


it = gen()
print(next(it))
try:
    next(it)
except ValueError as exc:
    show(exc.__traceback__)
