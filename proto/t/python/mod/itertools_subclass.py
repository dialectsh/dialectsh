# SPDX-License-Identifier: MIT
from itertools import chain, repeat, islice
class Window(islice):
    def __init__(self, *args, label):
        self.label = label
class Copies(repeat):
    def __new__(cls, *args, label):
        x = super().__new__(cls, *args)
        x.label = label
        return x
class Joined(chain):
    pass
w = Window(range(10), 3, label="A")
c = Copies(4, 2, label="B")
print(w.label, c.label, list(Joined(w, c)))
class Convert(map):
    def __init__(self, *args, label):
        self.label = label
m = Convert(str, [1, 2], label="C")
print(m.label, list(m))
