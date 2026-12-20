# SPDX-License-Identifier: MIT
import ipaddress as ip
v = ip.ip_address("127.0.0.1")
print(v + 4, v - 1, format(v, "#_x"), v.ipv6_mapped.is_loopback)
print(ip.ip_address("2002:ca00:1::").sixtofour)
print(ip.ip_address("fe80::a%zone").exploded)
a = ip.ip_interface("10.0.0.3/16")
b = ip.ip_interface("10.0.0.1/24")
print(a <= b, b >= a, a.network.compare_networks(b.network))
print(sorted([a.network, a.ip], key=ip.get_mixed_type_key))
