# SPDX-License-Identifier: MIT
import enum
class Switch(enum.Flag):
    ON = 1
    OFF = 2
print(enum.global_flag_repr(Switch.ON | Switch.OFF))
print(enum.global_str(Switch.ON), 'EnumDict' in enum.__all__)
