# SPDX-License-Identifier: MIT
import json
try: print(json.dumps({'a':1},sort_key=True))
except Exception as e: print(type(e).__name__)
try: json.loads("{}", object_hooks=None)
except TypeError: print("rejected")

class Custom:
    def __init__(self, value):
        self.value = value
    def decode(self, s):
        return self.value, s

print(json.loads(b"123", cls=Custom, value=42))
