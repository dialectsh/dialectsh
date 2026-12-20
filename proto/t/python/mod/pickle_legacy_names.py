# SPDX-License-Identifier: MIT
import collections, dbm, functools, pickle
def check():
    for cls in (collections.UserDict, collections.UserList, collections.UserString,
                dbm.whichdb, functools.reduce, int, str, range):
        for fix in (True, False):
            data = pickle.dumps(cls, 2, fix_imports=fix)
            print(data if fix else None, pickle.loads(data, fix_imports=fix) is cls)
check()
