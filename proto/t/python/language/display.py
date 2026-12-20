# SPDX-License-Identifier: MIT
print(None, True, 12, 1.0, -0.0, 'text')
print('alpha', 'beta', sep='|', end=':')
print('tail')
print()
print(['two\nlines', "it's", 3], (1,), {'n': None, 'empty': []}, {7})
cycle = []
cycle.append(cycle)
print(cycle)
print(f"{'é'!a} {'ok'!r} {3.14159:.2f} {5:04d} {255:#x} {'é':*^5s}")
print(f"{ValueError('bad')!r} {ValueError('bad')}")


class Display:
    def __repr__(self):
        return "Display()"

    def __str__(self):
        return "display"

    def __format__(self, spec):
        return "[" + spec + "]"


v = Display()
print(v, [v], f"{v:custom}")
