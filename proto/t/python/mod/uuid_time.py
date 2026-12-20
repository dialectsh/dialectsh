# SPDX-License-Identifier: MIT
import uuid, copy
u = uuid.uuid1(node=42, clock_seq=9)
print(u.node, u.clock_seq, u.version, u.is_safe is uuid.SafeUUID.unknown)
print(copy.copy(u) == u, uuid.uuid5(uuid.NAMESPACE_URL,b'abc'))
