# SPDX-License-Identifier: MIT
import pickle, pickletools
print(pickle.STOP, pickle.PROTO, pickle.BININT2)
for op, arg, pos in pickletools.genops(b'\x80\x03M\x01\x02.'):
    print(op.name, arg, pos)
