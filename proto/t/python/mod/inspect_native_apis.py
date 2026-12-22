# SPDX-License-Identifier: MIT
import inspect, os, pwd, re, sys, types, functools
for obj in (os.uname, pwd.getpwall, pwd.getpwnam, pwd.getpwuid, sys.displayhook,
            types.MemberDescriptorType.__get__, types.GetSetDescriptorType.__set__,
            types.GetSetDescriptorType.__delete__,
            re.Match.__new__,
            functools.wraps, functools.update_wrapper):
    print(inspect.signature(obj))
