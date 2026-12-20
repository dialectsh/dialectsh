# SPDX-License-Identifier: MIT
import uuid
u = uuid.UUID('{12345678-ABCD-4000-8023-0123456789ab}')
print(u, repr(u), u.hex, u.urn, u.bytes_le.hex(), u.fields, u.version, u.variant)
print(int(u), u.time, u.node, u.clock_seq, u == uuid.UUID(fields=u.fields))
print(uuid.UUID(bytes_le=u.bytes_le), uuid.UUID(int=0, version=4), uuid.NAMESPACE_DNS)
v = uuid.uuid4()
print(v.version, v.variant, len(v.bytes), v == uuid.UUID(bytes=v.bytes))
try:
    uuid.UUID(123)
except AttributeError as e:
    print(e)
