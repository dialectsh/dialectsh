# SPDX-License-Identifier: MIT
from typing import Protocol, runtime_checkable
@runtime_checkable
class HasData(Protocol):
    data: int
class Sample:
    @property
    def data(self): raise AssertionError
print(isinstance(Sample(), HasData), isinstance(object(), HasData))
try:
    issubclass(Sample, HasData)
except TypeError:
    print("data member")
