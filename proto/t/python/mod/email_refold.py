# SPDX-License-Identifier: MIT
from email import message_from_string, policy

m = message_from_string('X: first\n next\n\nbody', policy=policy.default)
print(m['X'])
print(repr(m.as_string()))
print(repr(m.as_string(policy=policy.default.clone(refold_source='all'))))
