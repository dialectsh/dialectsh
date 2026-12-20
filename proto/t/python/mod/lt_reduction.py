# SPDX-License-Identifier: MIT
from copy import copy, deepcopy
class Sample:
    def __init__(self, value):
        self.value = value
    def __reduce_ex__(self, protocol):
        return Sample, (self.value,), {"version": protocol}
s = Sample([])
memo = {}
d = deepcopy(s, memo)
print(copy(s).value is s.value, d.value is s.value, d.version)
print(memo[id(memo)][-1] is s)
import weakref
ref = weakref.ref(s)
print(copy(ref) is ref, deepcopy(ref) is ref)
