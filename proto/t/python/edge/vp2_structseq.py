# SPDX-License-Identifier: MIT
import os
import pwd

u = os.uname()
assert tuple(u) == (u.sysname, u.nodename, u.release, u.version, u.machine)
print(os.uname_result(range(5)))
for cls in (pwd.struct_passwd, os.uname_result):
    try:
        cls([])
    except TypeError:
        print(cls.__name__, cls.n_fields)
    else:
        raise AssertionError
account = pwd.getpwuid(os.getuid())
assert pwd.getpwnam(account.pw_name) == account
assert account in pwd.getpwall()
print(account.pw_uid == os.getuid())
