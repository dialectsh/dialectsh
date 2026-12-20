# SPDX-License-Identifier: MIT
import json
try: print(json.dumps(float('nan'),allow_nan=0))
except ValueError: print('rejected')
print(json.dumps('é',ensure_ascii=0))
try: print(json.dumps({(1,2):3},skipkeys=0))
except TypeError: print('rejected')
print(repr(json.loads('"\t"', strict=0)))
