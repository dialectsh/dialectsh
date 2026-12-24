# SPDX-License-Identifier: MIT
# After a seed the variates are CPython's (12 digits: the C library's pow may differ in the last one).
import random


def show(name, *args):
    values = [getattr(random, name)(*args) for _ in range(5)]
    print(name, args, " ".join(format(v, ".12g") for v in values))


random.seed(3)
for shape in (0.01, 0.5, 0.99, 1, 1.01, 2, 7.5, 1000):
    show("gammavariate", shape, 3)
    show("betavariate", shape, 2)
for n, p in ((0, 0.5), (1, 0.5), (10, 0.5), (10, 0.9), (19, 0.5), (20, 0.5), (100, 0.3), (100, 0.7), (10**6, 1e-9),
             (10**6, 0.25), (2**40, 0.6), (7, 0.0), (7, 1.0), (7, 1e-20)):
    show("binomialvariate", n, p)
for kappa in (0, 1e-3, 0.5, 4, 1e4, 1e9):
    show("vonmisesvariate", 1, kappa)
show("random")


class Fixed(random.Random):
    """Chosen numbers first, the ends of the range among them, and a count of the calls."""

    def random(self):
        self.asked += 1
        return self.numbers.pop(0) if self.numbers else super().random()


for numbers in ([0.0, 0.3, 0.2, 0.9], [1 - 2**-53, 0.4, 0.6, 0.1], [1e-7, 0.99, 0.7, 0.3]):
    for name, *args in (("gammavariate", 0.5, 1), ("gammavariate", 2.5, 1), ("binomialvariate", 5, 0.5),
                        ("binomialvariate", 100, 0.7), ("vonmisesvariate", 0, 2)):
        fixed = Fixed(1)
        fixed.asked, fixed.numbers = 0, list(numbers)
        print(name, args, format(getattr(fixed, name)(*args), ".12g"), fixed.asked)
for call in (lambda: random.binomialvariate(-1), lambda: random.binomialvariate(1, 1.5),
             lambda: random.gammavariate(0, 1), lambda: random.betavariate(1, -1)):
    try:
        call()
    except ValueError as e:
        print(e)
