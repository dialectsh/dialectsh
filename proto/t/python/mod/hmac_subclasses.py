# SPDX-License-Identifier: MIT
import hmac
class S(str):
    def __eq__(self, other):
        return False
print(hmac.compare_digest(S('x'), S('x')))
try:
    hmac.new(b'key', digestmod='')
except TypeError:
    print('missing')
