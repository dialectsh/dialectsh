# SPDX-License-Identifier: MIT
import pickle
for header in [b'\x80\x03', b'\x80\x04']:
    for name in [b'', b'list.append']:
        try:
            print(pickle.loads(header + b'cbuiltins\n' + name + b'\n.') is list.append)
        except (AttributeError, pickle.UnpicklingError) as e:
            print(type(e).__name__)
