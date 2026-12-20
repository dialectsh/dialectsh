# SPDX-License-Identifier: MIT
import json
try: print(json.JSONDecoder().decode(b'123'))
except Exception as e: print(type(e).__name__)
print(json.loads(b"123"))
