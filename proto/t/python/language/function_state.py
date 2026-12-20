# SPDX-License-Identifier: MIT
def outer(value):
    def read(a=2, /, b=False, *rest, x=None, y=4, **options):
        return value, a, b, rest, x, y, options

    def write(new):
        nonlocal value
        value = new

    def expose():
        return lambda: value

    return read, write, expose()

read, write, echo = outer(8)
print(read(), read.__name__, read.__qualname__)
code = read.__code__
print(code.co_qualname, code.co_varnames, code.co_argcount, code.co_posonlyargcount,
      code.co_kwonlyargcount, code.co_flags, code.co_freevars)
cell = read.__closure__[0]
print(cell is write.__closure__[0], cell is echo.__closure__[0])
print(cell.cell_contents)
write(37)
print(cell.cell_contents)
cell.cell_contents = False
print(read(), echo())
del cell.cell_contents
try:
    echo()
except NameError:
    print("unbound")
try:
    print(cell.cell_contents)
except ValueError:
    print("empty")
write(99)
print(type(cell).__name__, cell == type(cell)(99), read())
print(read.__defaults__, read.__kwdefaults__)
read.__defaults__ = (5,)
read.__kwdefaults__["x"] = 3
print(read(0), read(1, 2, 3, 4, extra=5))
del read.__kwdefaults__
try:
    read(4)
except TypeError:
    print("missing")
read.__kwdefaults__ = {"x": 7, "y": None}
read.__defaults__ = (9, False, None)
print(read())
read.__name__ = "alias"
read.__qualname__ = "module.alias"
print(read.__name__, read.__qualname__, read.__code__.co_name, read.__code__.co_qualname)
for field, value in [("__defaults__", []), ("__kwdefaults__", ()), ("__closure__", None),
                     ("__annotations__", []), ("__name__", 42), ("__qualname__", None)]:
    try:
        setattr(read, field, value)
    except (AttributeError, TypeError) as error:
        print(field, type(error).__name__)
