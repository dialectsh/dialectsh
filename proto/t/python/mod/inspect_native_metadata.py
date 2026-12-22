# SPDX-License-Identifier: MIT
import inspect
import functools
import os
import pwd
import re
import sys
import types

for obj in (functools.update_wrapper, functools.wraps, os.uname,
            pwd.getpwall, pwd.getpwnam, pwd.getpwuid, sys.displayhook,
            sys.__displayhook__, re.Match.__new__, re.Pattern.__new__,
            types.GetSetDescriptorType.__get__, types.GetSetDescriptorType.__set__,
            types.GetSetDescriptorType.__delete__, types.MemberDescriptorType.__get__,
            types.MemberDescriptorType.__set__, types.MemberDescriptorType.__delete__):
    sig = inspect.signature(obj)
    print(sig)
    bound = sig.bind_partial()
    print(len(bound.arguments))
