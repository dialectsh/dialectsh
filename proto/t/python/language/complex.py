# SPDX-License-Identifier: MIT
for z in [0j, -0j, 1j, -1j, 03J, 4_2.j, .25j, 1.2e-2J, -3+4j, complex(-0., 0.)]:
    print(type(z), z, z.real, z.imag, z.conjugate(), abs(z), bool(z), hash(z))
    print(+z is z, complex(z) is z, z.__complex__() is z, z.__getnewargs__())
    print(f"{z:+.2f}", format(z, "^#18"), format(z, ".2"), format(z, "+.4G"))
print(complex(imag=2), complex(False, True), complex(real=3j, imag=1+2j))
print(1j ** 4, (1+2j) ** 3, 1j ** -1, (-4)**.5, (3+4j)**.5, 1j**1j)
print(1e300j / 1e300j, 1e-300j / 1e-300j, 1e9999j, complex(1e999, -1e999))
for z in [1j, 4-2j, -0j, complex(-1., -0.)]:
    for y in [5, True, 0.125, -1j, 3+4j]:
        print(z+y, y+z, z-y, y-z, z*y, y*z, z/y, z == y, z != y)
print(sum([1j, 3, .5, 2j]), pow(2j, 3))
print(len({True, 1.0, 1, 1+0j}), {0j: 1, False: 2, 1j: 3}[0])
print({2**100: 42}[complex(2**100)], complex(2**100) == 2**100+1)
print(complex(2**53) == 2**53+1, 2**53+1 == complex(2**53))
for text in ["j", "-j", "J", "+3e-4j", " ( 1.2e+3-j ) ", "1_2+3_4j", "٣+４j", "inf-infj", "nan+nanj", "1 +2j", "1j+2", "1_", ""]:
    try:
        z = complex(text)
        print(z, z == z, z != z)
    except ValueError:
        print("invalid")
for op in [lambda: 1j < 2, lambda: 1j // 2, lambda: 1j % 2, lambda: int(1j), lambda: float(1j),
           lambda: 2j / 0, lambda: 0j**1j, lambda: complex(1, "j"), lambda: complex("1", 2),
           lambda: pow(1j, 2, 3), lambda: (1e300j)**2, lambda: format(2j, "020")]:
    try:
        print(op())
    except Exception as e:
        print(type(e).__name__)

class Number:
    def __complex__(self):
        print("convert")
        return 3j

    def __radd__(self, value):
        return "reverse"

class Derived(complex):
    def __new__(cls, x=1j):
        return super().__new__(cls, x)

    def __radd__(self, other):
        return "derived"

d = Derived()
print(type(d).__name__, type(+d), type(complex(d)), type(d * 2), d.real, d.imag)
print(complex(Number(), 1), d + Number(), 1j + d, d + 1j, d == 1j)
try:
    d.real = 1
except AttributeError:
    print("readonly")

class Index:
    def __index__(self):
        return 2

class Scalar:
    def __float__(self):
        return 2.5

class Tagged(complex):
    __slots__ = ("name",)

t = Tagged(2+1j)
t.name = "z"
print(t.name, t.real, t.imag, t.conjugate(), hasattr(t, "__dict__"))
print(complex(Index(), Scalar()), complex(Scalar(), Index()))
for args in [(1j, 2, 3), (2, 1j, 3), (2, 3, 1j)]:
    try:
        pow(*args)
    except ValueError as e:
        print(e)
