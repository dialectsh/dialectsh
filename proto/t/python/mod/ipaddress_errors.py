# SPDX-License-Identifier: MIT
import ipaddress as ip
for cls, value in [(ip.IPv4Address, "12.08.0.1"), (ip.IPv4Address, -5),
                   (ip.IPv6Address, "1::a::2"), (ip.IPv6Address, b"bad"),
                   (ip.IPv4Network, "10.0.0.1/255.0.1.0"), (ip.ip_interface, "bad")]:
    try:
        cls(value)
    except ValueError as e:
        print(type(e).__name__, e)
