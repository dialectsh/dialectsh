# SPDX-License-Identifier: MIT
# Mapping setup precedes the first instruction, even for nested annotations.
print(__annotations__)
if False:
    skipped: missing


def mark(label, value):
    print(label)
    return value


count: mark("type", int) = mark("value", 3)
(count): mark("discarded", bool)
field: str
print(__annotations__)
try:
    print(field)
except NameError:
    print("unassigned")

values = {}
mark("container", values)[mark("index", 1)]: mark("no load", int)
mark("target", values)[mark("key", 2)]: mark("stored", values.copy()) = mark("rhs", 4)
mark("receiver", None).missing: mark("no attribute read", float)
print(values, __annotations__)


def local():
    (values): missing
    mark("local", values)[mark("subscript", 1)]: missing
    item: missing = 7
    print(values, item)
    count: missing
    return count


try:
    local()
except UnboundLocalError:
    print("local shadows global")

prior = __annotations__
__annotations__ = {}
new: list
print(prior, __annotations__)
try:
    bad: missing = 10
except NameError:
    print(bad, __annotations__)
