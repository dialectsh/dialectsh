# SPDX-License-Identifier: MIT
import pickle
try: print(pickle.loads(b"\x80\x04\x95" + (99).to_bytes(8,"little") + b"N."))
except Exception as e: print(type(e).__name__)
