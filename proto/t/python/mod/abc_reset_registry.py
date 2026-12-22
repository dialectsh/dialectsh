# SPDX-License-Identifier: MIT
from abc import ABC
from collections.abc import Sized

class Measure(ABC): pass
class Shape: pass

Measure.register(Shape)
print(issubclass(Shape, Measure))
Measure._abc_registry_clear()
Measure._abc_caches_clear()
print(issubclass(Shape, Measure))
print(issubclass(Shape, Sized))
Shape.__len__ = lambda self: 1
print(issubclass(Shape, Sized))
Sized._abc_caches_clear()
print(issubclass(Shape, Sized))
