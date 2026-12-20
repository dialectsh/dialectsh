# SPDX-License-Identifier: MIT
from dataclasses import dataclass
@dataclass
class Node:
    child: object = None
n = Node()
n.child = n
print(n)
