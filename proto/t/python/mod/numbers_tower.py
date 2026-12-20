# SPDX-License-Identifier: MIT
from numbers import *
for x in [True, 1, 2.5, 3j]:
    print([isinstance(x,c) for c in (Number,Complex,Real,Rational,Integral)])
