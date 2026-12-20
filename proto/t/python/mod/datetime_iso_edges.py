# SPDX-License-Identifier: MIT
from datetime import datetime

dt = datetime(2024, 6, 12, 12)
print(datetime.fromisoformat(dt.isoformat(chr(0xd800))) == dt)
for text in ["2024W01309", "2024W013409", "2024W01309:30"]:
    print(datetime.fromisoformat(text))
try:
    dt.__format__(2)
except TypeError as e:
    print("must be str, not int" in str(e))

class Custom(datetime):
    def strftime(self, fmt):
        return fmt.upper()

print(format(Custom(2024, 1, 1), "hello"))
