# SPDX-License-Identifier: MIT
from fractions import Fraction
import copy
import pickle

class Ratio(Fraction):
    pass

x = Ratio(5, 6)
x.__init__(2, 3)
for y in (copy.copy(x), copy.deepcopy(x), pickle.loads(pickle.dumps(x))):
    print(type(y).__name__, y, y is x)
print(type(x / 2).__name__)
