# SPDX-License-Identifier: MIT
from datetime import datetime
for text in ["+0000 GMT", "+0300 UTC"]:
    dt = datetime.strptime(text, "%z %Z")
    print(dt.strftime("%z %Z"))
