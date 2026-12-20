# SPDX-License-Identifier: MIT
import os

with open("/proc/self/status") as status:
    fields = dict(line.split(":", 1) for line in status if ":" in line)

print(os.geteuid() == int(fields["Uid"].split()[1]))
print(os.getegid() == int(fields["Gid"].split()[1]))
print(os.getgroups() == [int(group) for group in fields["Groups"].split()])
for read in (os.geteuid, os.getegid, os.getgroups):
    try:
        read(1)
    except TypeError:
        print("no arguments")
