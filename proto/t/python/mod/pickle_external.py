# SPDX-License-Identifier: MIT
import pickle
for value in (b'abc', bytearray(b'abc')):
    b = pickle.PickleBuffer(value)
    a, c = pickle.loads(pickle.dumps((b, b), 5))
    print(type(a).__name__, a is c, b.raw().readonly)
    data = []
    code = pickle.dumps(b, 5, buffer_callback=data.append)
    print(pickle.loads(code, buffers=data) is b)
    try:
        pickle.loads(code, buffers=[])
    except pickle.UnpicklingError:
        print("missing")
    b.release()
