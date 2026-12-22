# SPDX-License-Identifier: MIT
from collections.abc import Container, Sized, Set
from functools import singledispatch

class Sample(Sized):
    def __len__(self):
        return 2

@singledispatch
def describe(x):
    return "other"

describe.register(Sized, lambda x: "sized")
describe.register(Container, lambda x: "container")
describe.register(Set, lambda x: "set")
Container.register(Sample)
print(describe(Sample()))
Set.register(Sample)
print(describe(Sample()))
