# SPDX-License-Identifier: MIT
import pickle, copyreg
for code in (50, 900, 200000):
    key = ('builtins', 'len', code)
    copyreg.add_extension(*key)
    for protocol in range(2, 6):
        print(pickle.loads(pickle.dumps(len, protocol)) is len)
    print(copyreg._extension_cache[code] is len)
    copyreg.remove_extension(*key)
    print(code in copyreg._extension_cache)
