# SPDX-License-Identifier: MIT
from urllib.parse import _Quoter
q = _Quoter(b'+')
print(type(q.safe).__name__, q[43], q[255], q[256], q[-1])
