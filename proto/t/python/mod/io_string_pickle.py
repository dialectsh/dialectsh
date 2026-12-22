# SPDX-License-Identifier: MIT
import io
import pickle

for nl in (None, "", "\r\n"):
    buf = io.StringIO("é\na", newline=nl)
    buf.seek(1)
    other = pickle.loads(pickle.dumps(buf))
    print(other.tell(), repr(other.read()))
