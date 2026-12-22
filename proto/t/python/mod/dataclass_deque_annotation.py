# SPDX-License-Identifier: MIT
from collections import deque
from dataclasses import dataclass
@dataclass
class Work:
    items: deque
print(Work.__doc__, deque.__module__)
