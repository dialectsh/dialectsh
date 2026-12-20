# SPDX-License-Identifier: MIT
def leaf():
    try:
        assert top.gi_running and top.gi_yieldfrom is None
        yield "start"
    except KeyError:
        yield "caught"
    finally:
        print("cleanup", top.gi_yieldfrom)


def relay(source):
    yield from source


def outer():
    yield from relay(leaf())
    yield "between"
    yield from items


items = iter([1, 2, 3])
top = outer()
assert top.gi_yieldfrom is None
print(next(top))
middle = top.gi_yieldfrom
inner = middle.gi_yieldfrom
print(middle.gi_code.co_name, inner.gi_code.co_name, inner.gi_yieldfrom)
print(top.throw(KeyError), top.gi_yieldfrom is middle, middle.gi_yieldfrom is inner)
print(next(top), top.gi_yieldfrom, middle.gi_yieldfrom)
print(next(top), top.gi_yieldfrom is items, next(items))
print(list(top), top.gi_yieldfrom)

top = outer()
print(next(top))
top.close()
print(top.gi_yieldfrom, top.gi_code is outer.__code__)
