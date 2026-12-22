# SPDX-License-Identifier: MIT
from functools import total_ordering

@total_ordering
class Score(int):
    pass

@total_ordering
class ByName(type):
    def __lt__(cls, other):
        return cls.__name__ < other.__name__

class Alpha(metaclass=ByName):
    pass

class Beta(metaclass=ByName):
    pass

print(Score(1) <= Score(2), Alpha > Beta, Beta >= Alpha)
