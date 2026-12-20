# SPDX-License-Identifier: MIT
import pickle
p = pickle.PickleBuffer(bytearray(b'abc'))
print(bytes(p), bytearray(p))
def handle(b):
    b.release()
    return True
print(pickle.loads(pickle.dumps(p, 5, buffer_callback=handle)))
