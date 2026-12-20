# SPDX-License-Identifier: MIT
import ipaddress as ip
for s in ['127.0.0.1','8.8.8.8','2001:0db8::1','::1','::ffff:192.0.2.1']:
    a=ip.ip_address(s)
    print(a, a.version, a.exploded, a.is_private, a.is_global, a.is_loopback, int(a))
for s in ['192.168.0.3/30','2001:db8::1/126']:
    a=ip.ip_interface(s)
    n=ip.ip_network(s,strict=[])
    print(a,a.ip,a.network,n.netmask,n.num_addresses,a.ip in n)
    print(list(n.hosts()),list(n.subnets()),n[-1])
print(n.supernet(),n.subnet_of(n.supernet()),n.overlaps(n.supernet()))
for s in ('2001:3::','2002::','100::1','192.0.0.9','100.64.0.1'):
    a=ip.ip_address(s)
    print(a.is_private,a.is_global,a.is_reserved)
