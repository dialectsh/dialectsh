# SPDX-License-Identifier: MIT
class Matrix:
    def __init__(self, value):
        self.value = value

    def __matmul__(self, other):
        if isinstance(other, Matrix):
            return self.value * other.value
        return NotImplemented

    def __rmatmul__(self, other):
        return other - self.value


class Submatrix(Matrix):
    def __rmatmul__(self, other):
        return other.value + self.value


class MutableMatrix(Matrix):
    def __imatmul__(self, other):
        if isinstance(other, Matrix):
            self.value *= other.value
            return self
        return NotImplemented


class InplaceFallback(Matrix):
    def __imatmul__(self, other):
        return NotImplemented


print(1 + Matrix(3) @ Matrix(4) * 2)
print(20 @ Matrix(3) @ Matrix(4), Matrix(10) @ Submatrix(3))
matrix = MutableMatrix(5)
alias = matrix
matrix @= Matrix(4)
print(matrix is alias, alias.value)
fallback = InplaceFallback(2)
fallback @= Matrix(5)
print(fallback)

for test in (lambda: 1 @ 2, lambda: Matrix(1) @ None):
    try:
        test()
    except TypeError:
        print("unsupported operand")
