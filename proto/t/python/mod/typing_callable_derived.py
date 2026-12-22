# SPDX-License-Identifier: MIT
from typing import Callable

class Callback(Callable):
    def __call__(self, x):
        return x

alias = Callback[[int], str]
print(alias.__args__)
print(alias.__origin__ is Callback, type(alias()) is Callback)
