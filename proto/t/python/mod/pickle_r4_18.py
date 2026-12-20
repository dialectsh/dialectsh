# SPDX-License-Identifier: MIT
import pickle, io
f = io.BytesIO()
try: pickle.dump(1, f, 4, protocol=5)
except TypeError: pass
print(bool(f.getvalue()))
