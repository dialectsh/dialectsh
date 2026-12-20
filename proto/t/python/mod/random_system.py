# SPDX-License-Identifier: MIT
import random, uuid, hmac
r = random.SystemRandom()
print(len(r.randbytes(9)), 0 <= r.getrandbits(15) < 32768, 0 <= r.random() < 1)
print(uuid.uuid3(uuid.NAMESPACE_DNS, 'abc'), uuid.uuid5(uuid.NAMESPACE_DNS, 'abc'))
h = hmac.HMAC.__new__(hmac.HMAC)
h._init_old(b'key', b'msg', digestmod='sha256')
print(h.copy().hexdigest())
