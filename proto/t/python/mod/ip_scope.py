# SPDX-License-Identifier: MIT
import ipaddress as ip
a = ip.ip_address('fe80::1%eth0')
print(a, a.scope_id, a == ip.ip_address('fe80::1%eth1'), int(a) == int(ip.ip_address('fe80::1')))
print(ip.ip_network('fe80::%eth0/64'))
i = ip.ip_interface('fe80::1%eth0/64')
print(i, i.scope_id, i.ip, i.with_prefixlen)
for bad in ('::1%', '::1%a%b', '::1%a/b'):
    try:
        ip.IPv6Address(bad)
    except ip.AddressValueError:
        print('invalid')
