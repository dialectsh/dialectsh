# SPDX-License-Identifier: MIT
from urllib.parse import urlencode
class Code(str):
    pass
print(urlencode({'code': Code('AB')}, doseq=True))

class Raw(bytes):
    pass
print(urlencode({'code': Raw(b'\xff')}, doseq=True))
