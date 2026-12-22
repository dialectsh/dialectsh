# SPDX-License-Identifier: MIT
from enum import Flag, IntFlag, KEEP

class Access(Flag):
    READ = 1
    WRITE = 2
    ALL = 15

class Mask(int, Flag):
    READ = 1
    WRITE = 2

class Base(Flag, boundary=KEEP):
    pass

class Extra(Base):
    READ = 1
    ALL = 15

print(Flag._boundary_, IntFlag._boundary_, Extra._boundary_)
print(~Access.READ is Access.WRITE, (~Access.ALL).value)
print(~Mask.READ is Mask.WRITE, (Mask.READ | Mask.WRITE).value)
print((~Extra.READ).value)
