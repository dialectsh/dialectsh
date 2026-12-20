# SPDX-License-Identifier: MIT
for z in [-2j, 1+.5j, -1+3j, -2.0-1j, 1j, 2+3j, 2, 1.5, True, 4+9j]:
    match z:
        case -2j | 1+.5j | -1+3j | -2.0-1j:
            print("literal", z)
        case 2-0j:
            print("real", z)
        case complex(real=real, imag=3):
            print("class", real)
        case complex(imag=y):
            print(y)
        case _:
            print("other")
match {-3+1j: 1, 4j: 2, 1: 3, 2**66+2j: 4}:
    case {-3+1j: a, 4j: b, 1-0j: c, 0x40000000000000000+2j: d}:
        print(a,b,c,d)
class Echo:
    def __eq__(self, other):
        print(other)
        return False

match Echo():
    case -1j | 0-1j | -0.0-1j | -0.0+1j | -0.0-0j:
        assert False
