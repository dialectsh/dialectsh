# SPDX-License-Identifier: MIT
import stat
mode = stat.S_IFDIR | stat.S_ISVTX | stat.S_IRWXU
print(stat.S_ISDIR(mode), stat.S_ISREG(mode), stat.filemode(mode), stat.S_IMODE(mode))
