# SPDX-License-Identifier: MIT
from enum import Flag, auto, nonmember
class Access(Flag):
    READ = 4
    WRITE = auto()
    BOTH = nonmember(READ | WRITE)
print(Access.WRITE.value, Access.BOTH)
