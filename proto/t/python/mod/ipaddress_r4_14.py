# SPDX-License-Identifier: MIT
from ipaddress import ip_network
print(ip_network("10.0.0.0/8") < ip_network("10.0.0.0/16"))
