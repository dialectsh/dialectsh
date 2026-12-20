# SPDX-License-Identifier: MIT
from functools import update_wrapper, wraps
def source(): pass
def dest(): pass
source.data = {"b": 2}
dest.data = {"a": 1}
update_wrapper(dest, source, (), ("data",))
print(dest.__name__, dest.data, dest.__wrapped__ is source)
try:
    wraps(source, updated=("missing",))(dest)
except AttributeError:
    print("missing target")
