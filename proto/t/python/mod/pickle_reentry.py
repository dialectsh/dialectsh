# SPDX-License-Identifier: MIT
import pickle, io

class Record:
    def __reduce__(self):
        try:
            writer.dump(None)
        except RuntimeError:
            print("busy")
        return int, (42,)

out = io.BytesIO()
writer = pickle.Pickler(out)
writer.dump(Record())
writer.dump(123)
out.seek(0)
reader = pickle.Unpickler(out)
print(reader.load(), reader.load())
