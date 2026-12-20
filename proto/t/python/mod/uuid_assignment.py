# SPDX-License-Identifier: MIT
import uuid
u = uuid.UUID(int=42)
try:
    u.int = 12
except TypeError as e:
    print(e)
print(u.int)
