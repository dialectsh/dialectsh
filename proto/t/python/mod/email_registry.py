# SPDX-License-Identifier: MIT
from email.headerregistry import Address, Group, HeaderRegistry
a = Address("Ada", addr_spec="ada@example.org")
print(a.username, a.domain, str(Group("Team", [a])))
h = HeaderRegistry()("X-Test", "hello")
print(h.name, str(h), h.defects)
