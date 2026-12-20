# SPDX-License-Identifier: MIT
import struct, time, platform
class Record(struct.Struct):
    pass
s = Record('<I')
print(s.size)
s.__init__('B')
print(s.pack(65), time._STRUCT_TM_ITEMS, len(platform.libc_ver()))
