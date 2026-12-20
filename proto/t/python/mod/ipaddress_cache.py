# SPDX-License-Identifier: MIT
import ipaddress
n = ipaddress.ip_network("2001:db8::/64")
print("hostmask" in vars(n), "broadcast_address" in vars(n))
print(n.hostmask, n.broadcast_address)
print("hostmask" in vars(n), "broadcast_address" in vars(n))
print(n._string_from_ip_int(15), n._prefix_from_prefix_string("48"))
