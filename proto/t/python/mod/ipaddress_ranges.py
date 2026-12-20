# SPDX-License-Identifier: MIT
import ipaddress as ip
n = ip.ip_network("10.0.0.0/28")
print(list(n.address_exclude(ip.ip_network("10.0.0.8/30"))))
print(list(ip.collapse_addresses([n[5], n, n[-1]+1])))
print(list(ip.summarize_address_range(ip.ip_address("::1"), ip.ip_address("::7"))))
print(ip.v4_int_to_packed(256), ip.v6_int_to_packed(255)[-1])
it = n.subnets(-1)
try:
    next(it)
except ValueError:
    print("deferred")
scoped = ip.ip_network("2001::%eth0/96")
print(list(ip.collapse_addresses([scoped, ip.ip_network("2001::%eth0/100")])))
print(list(ip._find_address_range([n[1], n[2], n[4]])))
