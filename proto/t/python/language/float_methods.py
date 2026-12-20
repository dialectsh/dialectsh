# SPDX-License-Identifier: MIT
for text in ["0", "-0x0.p0", " +0X.FP-1\t", "ff", "-ab.cd", "1.00000000000008", "1.00000000000008001",
             "0x1.fffffffffffffp1023", "-1p-1022", "1p-1074", "-1p-1075", "1.1p-1075", "Inf", "-inFiniTy", "+NaN"]:
    x = float.fromhex(text)
    print(x.hex(), float.hex(x), x.real.hex(), x.imag.hex(), x.is_integer(), x.conjugate().hex())
    try:
        a, b = x.as_integer_ratio()
        print(a, b, a / b == x, x.__trunc__(), x.__floor__(), x.__ceil__())
    except (ValueError, OverflowError) as e:
        print(type(e).__name__, str(e))
for text in ["", "+", "0x", "0x.p1", "f.p", "1_2", "0x0x1", "3.4.5", "1p+2a", "1 p0", "１２", "nan()", "1p1024", "1p1024!"]:
    try:
        print(float.fromhex(text))
    except Exception as e:
        print(type(e).__name__, str(e))

print(float.__getformat__("float"), (0.0).__getformat__("double"), (3.125).__getnewargs__())
for op in [lambda: float.__pow__(2., 3, 5), lambda: float.__format__(1., 2), lambda: float.hex(1), lambda: float.fromhex(2), lambda: float.fromhex(b"f"), lambda: float.__getformat__("int"),
           lambda: float.fromhex(string="ff"), lambda: float("inf").__trunc__(), lambda: float("nan").__ceil__()]:
    try:
        print(op())
    except Exception as e:
        print(type(e).__name__)


class Plain(float):
    pass


class Offset(float):
    def __new__(cls, x):
        return super().__new__(cls, x + 1)


class Label(float):
    def __init__(self, value, label="default"):
        self.label = label

    def __float__(self):
        return 42.0

    def __str__(self):
        return self.label


for x in [Plain.fromhex("1.8"), Offset.fromhex("1.8"), Label.fromhex("1.8"), Label(-2.5, label="sample")]:
    print(type(x).__name__, getattr(x, "label", None), x.hex(), x.as_integer_ratio(), x.__getnewargs__())
    print(x.__format__(""), float.__format__(x, ".2f"), x.__pow__(2, None), x.__rpow__(4, None))
    print(type(x.real), type(x.imag), type(x.conjugate()), x.real, x.imag, float(x), round(x), type(round(x, 0)))
    try:
        x.real = 1
    except AttributeError:
        print("readonly")
try:
    Plain(x=2.5)
except TypeError:
    print("positional")

print(int.__pow__(2, 3, 5), int.__rpow__(2, 3, 5), int.__pow__(2, 3., 5), int.__format__(15, "#x"))
