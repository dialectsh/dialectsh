# SPDX-License-Identifier: MIT
import enum

PORT_B = 3
PORT_A = 3
PORT_C = 1
kind = enum.IntEnum._convert_("Port", __name__, lambda n: n.startswith("PORT_"), as_global=True)
print(kind is Port, PORT_A is PORT_B, [x.name for x in Port])
print(repr(PORT_A), str(PORT_A))

@enum.global_enum
class Access(enum.Flag):
    READ = 1
    WRITE = 2

print(repr(READ | WRITE), str(READ))
