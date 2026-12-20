# SPDX-License-Identifier: MIT
import hmac, hashlib
h = hmac.new(b'key'*50, b'm', digestmod=hashlib.sha512)
c = h.copy()
h.update(b'sg')
print(h.name, h.digest_size, h.block_size, h.hexdigest(), c.hexdigest())
print(hmac.compare_digest(h.digest(), hmac.digest(b'key'*50,b'msg','sha512')))
print(hmac.compare_digest('a','b'), hmac.compare_digest(b'x',b'xy'))
