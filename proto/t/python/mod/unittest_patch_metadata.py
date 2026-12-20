# SPDX-License-Identifier: MIT
from unittest.mock import patch
class A:
    value = 2
def read(): return A.value
read.label = "before"
wrapped = patch.object(A, "value", 3)(read)
print(wrapped.label, wrapped(), read())
